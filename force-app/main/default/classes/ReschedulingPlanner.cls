/**
 * Pure planning logic for GenerateReschedulingPlan. Chooses a replacement slot
 * for each affected appointment. Performs no SOQL, no DML and no callouts.
 *
 * Rule selection, in order:
 *  1. Patient's preferred provider is the absent doctor -> SAME_DOCTOR
 *  2. Preferred time of day is Morning                   -> MORNING
 *  3. Time of day or gender is explicitly No Preference  -> EARLIEST_AVAILABLE
 *  4. Nothing set                                        -> NO_PREFERENCE (same doctor)
 *
 * Preferred days and a Morning/Afternoon time of day are hard restrictions
 * under every rule. A Male/Female provider-gender restriction cannot be
 * verified (no gender data exists for doctors), so it is sent to manual review.
 */
public inherited sharing class ReschedulingPlanner {

    public static final String NO_PREFERENCE_VALUE = 'No Preference';
    public static final String MORNING_VALUE = 'Morning';
    public static final String AFTERNOON_VALUE = 'Afternoon';
    private static final Integer NOON_HOUR = 12;
    private static final List<String> DAY_NAMES = new List<String>{
        'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'
    };

    /** Everything the planner needs; built by the caller. */
    public class Context {
        public Id absentDoctorId;
        public Datetime absenceEnd;
        public String timeZoneId = 'GMT';
        public List<ReschedulingModels.AffectedAppointment> appointments =
            new List<ReschedulingModels.AffectedAppointment>();
        public Map<Id, ReschedulingModels.Doctor> doctorsById = new Map<Id, ReschedulingModels.Doctor>();
        public Map<Id, Set<Id>> requiredSkillsByWorkType = new Map<Id, Set<Id>>();
        public Map<Id, List<ReschedulingModels.Slot>> slotsByWorkType =
            new Map<Id, List<ReschedulingModels.Slot>>();
        public Set<Id> unavailableWorkTypes = new Set<Id>();
        public Set<Id> limitedWorkTypes = new Set<Id>();
    }

    private class Interval {
        Datetime startTime;
        Datetime endTime;
        Interval(Datetime startTime, Datetime endTime) {
            this.startTime = startTime;
            this.endTime = endTime;
        }
    }

    /**
     * @param context Appointments, doctors and candidate slots
     * @return One decision per appointment, in processing order
     */
    public static List<ReschedulingModels.Decision> plan(Context context) {
        List<ReschedulingModels.Decision> decisions = new List<ReschedulingModels.Decision>();
        if (context == null || context.appointments == null) {
            return decisions;
        }
        Map<Id, List<Interval>> busyByDoctor = new Map<Id, List<Interval>>();
        Map<Id, List<Interval>> busyByPatient = new Map<Id, List<Interval>>();

        for (ReschedulingModels.AffectedAppointment appointment : sortedAppointments(context.appointments)) {
            ReschedulingModels.Decision decision = decide(appointment, context, busyByDoctor, busyByPatient);
            decisions.add(decision);
        }
        return decisions;
    }

    /**
     * @param prefs Patient preferences, may be null
     * @param absentDoctorId The absent doctor
     * @return The rule that applies to the patient
     */
    public static ReschedulingModels.Rule classify(ReschedulingModels.Preferences prefs, Id absentDoctorId) {
        if (prefs == null) {
            return ReschedulingModels.Rule.NO_PREFERENCE;
        }
        if (prefs.providerId != null && prefs.providerId == absentDoctorId) {
            return ReschedulingModels.Rule.SAME_DOCTOR;
        }
        if (prefs.timeOfDay == MORNING_VALUE) {
            return ReschedulingModels.Rule.MORNING;
        }
        if (prefs.timeOfDay == NO_PREFERENCE_VALUE || prefs.gender == NO_PREFERENCE_VALUE) {
            return ReschedulingModels.Rule.EARLIEST_AVAILABLE;
        }
        return ReschedulingModels.Rule.NO_PREFERENCE;
    }

    /**
     * @param prefs Patient preferences, may be null
     * @return Short human-readable summary of the saved preferences
     */
    public static String summarize(ReschedulingModels.Preferences prefs) {
        if (prefs == null) {
            return 'No preferences recorded';
        }
        List<String> parts = new List<String>();
        if (prefs.providerId != null) {
            parts.add('Preferred provider set');
        }
        if (!prefs.days.isEmpty()) {
            parts.add('Days: ' + String.join(new List<String>(prefs.days), ', '));
        }
        if (String.isNotBlank(prefs.timeOfDay)) {
            parts.add('Time of day: ' + prefs.timeOfDay);
        }
        if (String.isNotBlank(prefs.gender)) {
            parts.add('Provider gender: ' + prefs.gender);
        }
        return parts.isEmpty() ? 'No preferences recorded' : String.join(parts, '; ');
    }

    // ─── Private helpers ─────────────────────────────────────────────────

    private static List<ReschedulingModels.AffectedAppointment> sortedAppointments(
        List<ReschedulingModels.AffectedAppointment> appointments
    ) {
        List<ReschedulingModels.AffectedAppointment> sorted =
            new List<ReschedulingModels.AffectedAppointment>(appointments);
        // Insertion sort by start time, then Id: deterministic and stable.
        for (Integer i = 1; i < sorted.size(); i++) {
            ReschedulingModels.AffectedAppointment current = sorted[i];
            Integer j = i - 1;
            while (j >= 0 && isAfter(sorted[j], current)) {
                sorted[j + 1] = sorted[j];
                j--;
            }
            sorted[j + 1] = current;
        }
        return sorted;
    }

    private static Boolean isAfter(
        ReschedulingModels.AffectedAppointment left,
        ReschedulingModels.AffectedAppointment right
    ) {
        if (left.startTime != right.startTime) {
            return left.startTime > right.startTime;
        }
        return String.valueOf(left.appointmentId) > String.valueOf(right.appointmentId);
    }

    private static ReschedulingModels.Decision decide(
        ReschedulingModels.AffectedAppointment appointment,
        Context context,
        Map<Id, List<Interval>> busyByDoctor,
        Map<Id, List<Interval>> busyByPatient
    ) {
        ReschedulingModels.Decision decision = new ReschedulingModels.Decision();
        decision.appointmentId = appointment.appointmentId;
        decision.rule = classify(appointment.prefs, context.absentDoctorId);

        if (appointment.prefs != null && isGenderRestricted(appointment.prefs.gender)) {
            return flag(decision, 'GENDER_RESTRICTION_UNVERIFIABLE',
                'Patient requires a ' + appointment.prefs.gender.toLowerCase()
                + ' provider, but no provider gender data exists to verify eligibility.');
        }
        if (appointment.workTypeId == null || appointment.durationMinutes == null || appointment.durationMinutes <= 0) {
            return flag(decision, 'MISSING_WORK_TYPE', 'The appointment has no work type or duration.');
        }
        if (context.limitedWorkTypes.contains(appointment.workTypeId)) {
            return flag(decision, 'SEARCH_LIMIT_REACHED', 'The slot search limit was reached before this appointment.');
        }
        if (context.unavailableWorkTypes.contains(appointment.workTypeId)) {
            return flag(decision, 'SLOT_SEARCH_UNAVAILABLE', 'The scheduling service could not return slots.');
        }

        Set<Id> eligibleDoctorIds = eligibleDoctors(appointment, decision.rule, context);
        if (eligibleDoctorIds.isEmpty()) {
            return flag(decision, 'NO_ELIGIBLE_DOCTOR', 'No eligible doctor is available for this appointment.');
        }

        ReschedulingModels.Slot best = bestSlot(appointment, decision.rule, eligibleDoctorIds, context,
            busyByDoctor, busyByPatient);
        if (best == null) {
            return flag(decision, 'NO_SLOT_FOUND', 'No suitable slot matches the patient restrictions.');
        }

        Datetime slotEnd = best.startTime.addMinutes(appointment.durationMinutes);
        reserve(busyByDoctor, best.doctorId, best.startTime, slotEnd);
        reserve(busyByPatient, appointment.accountId, best.startTime, slotEnd);
        decision.recommended = true;
        decision.doctorId = best.doctorId;
        decision.startTime = best.startTime;
        decision.endTime = slotEnd;
        decision.reasonCode = decision.rule.name();
        decision.reasonText = reasonFor(decision.rule);
        return decision;
    }

    private static ReschedulingModels.Decision flag(
        ReschedulingModels.Decision decision, String code, String text
    ) {
        decision.recommended = false;
        decision.reasonCode = code;
        decision.reasonText = text;
        return decision;
    }

    private static Boolean isGenderRestricted(String gender) {
        return String.isNotBlank(gender) && gender != NO_PREFERENCE_VALUE;
    }

    private static Set<Id> eligibleDoctors(
        ReschedulingModels.AffectedAppointment appointment,
        ReschedulingModels.Rule rule,
        Context context
    ) {
        Set<Id> result = new Set<Id>();
        Boolean sameDoctorOnly = rule == ReschedulingModels.Rule.SAME_DOCTOR
            || rule == ReschedulingModels.Rule.NO_PREFERENCE;
        Set<Id> requiredSkills = context.requiredSkillsByWorkType.get(appointment.workTypeId);
        for (ReschedulingModels.Doctor doctor : context.doctorsById.values()) {
            if (sameDoctorOnly && doctor.id != context.absentDoctorId) {
                continue;
            }
            if (appointment.territoryId != null && !doctor.territoryIds.contains(appointment.territoryId)) {
                continue;
            }
            if (requiredSkills != null && !doctor.skillIds.containsAll(requiredSkills)) {
                continue;
            }
            result.add(doctor.id);
        }
        return result;
    }

    private static ReschedulingModels.Slot bestSlot(
        ReschedulingModels.AffectedAppointment appointment,
        ReschedulingModels.Rule rule,
        Set<Id> eligibleDoctorIds,
        Context context,
        Map<Id, List<Interval>> busyByDoctor,
        Map<Id, List<Interval>> busyByPatient
    ) {
        List<ReschedulingModels.Slot> slots = context.slotsByWorkType.get(appointment.workTypeId);
        ReschedulingModels.Slot best = null;
        if (slots == null) {
            return best;
        }
        for (ReschedulingModels.Slot slot : slots) {
            if (!isCandidate(slot, appointment, rule, eligibleDoctorIds, context, busyByDoctor, busyByPatient)) {
                continue;
            }
            if (best == null || isBetter(slot, best)) {
                best = slot;
            }
        }
        return best;
    }

    private static Boolean isCandidate(
        ReschedulingModels.Slot slot,
        ReschedulingModels.AffectedAppointment appointment,
        ReschedulingModels.Rule rule,
        Set<Id> eligibleDoctorIds,
        Context context,
        Map<Id, List<Interval>> busyByDoctor,
        Map<Id, List<Interval>> busyByPatient
    ) {
        if (slot.startTime == null || slot.endTime == null || !eligibleDoctorIds.contains(slot.doctorId)) {
            return false;
        }
        if (slot.startTime < context.absenceEnd) {
            return false;
        }
        Datetime appointmentEnd = slot.startTime.addMinutes(appointment.durationMinutes);
        if (slot.endTime < appointmentEnd) {
            return false;
        }
        if (!matchesDayAndTime(slot.startTime, appointment.prefs, rule, context.timeZoneId)) {
            return false;
        }
        return !overlaps(busyByDoctor.get(slot.doctorId), slot.startTime, appointmentEnd)
            && !overlaps(busyByPatient.get(appointment.accountId), slot.startTime, appointmentEnd);
    }

    private static Boolean matchesDayAndTime(
        Datetime startTime,
        ReschedulingModels.Preferences prefs,
        ReschedulingModels.Rule rule,
        String timeZoneId
    ) {
        Integer hour = Integer.valueOf(startTime.format('H', timeZoneId));
        if (rule == ReschedulingModels.Rule.MORNING && hour >= NOON_HOUR) {
            return false;
        }
        if (prefs == null) {
            return true;
        }
        if (!prefs.days.isEmpty()) {
            Integer dayNumber = Integer.valueOf(startTime.format('u', timeZoneId));
            if (!prefs.days.contains(DAY_NAMES[dayNumber - 1])) {
                return false;
            }
        }
        if (prefs.timeOfDay == MORNING_VALUE && hour >= NOON_HOUR) {
            return false;
        }
        return !(prefs.timeOfDay == AFTERNOON_VALUE && hour < NOON_HOUR);
    }

    private static Boolean isBetter(ReschedulingModels.Slot candidate, ReschedulingModels.Slot current) {
        if (candidate.startTime != current.startTime) {
            return candidate.startTime < current.startTime;
        }
        return String.valueOf(candidate.doctorId) < String.valueOf(current.doctorId);
    }

    private static Boolean overlaps(List<Interval> intervals, Datetime startTime, Datetime endTime) {
        if (intervals == null) {
            return false;
        }
        for (Interval interval : intervals) {
            if (startTime < interval.endTime && interval.startTime < endTime) {
                return true;
            }
        }
        return false;
    }

    private static void reserve(Map<Id, List<Interval>> busy, Id key, Datetime startTime, Datetime endTime) {
        if (!busy.containsKey(key)) {
            busy.put(key, new List<Interval>());
        }
        busy.get(key).add(new Interval(startTime, endTime));
    }

    private static String reasonFor(ReschedulingModels.Rule rule) {
        if (rule == ReschedulingModels.Rule.SAME_DOCTOR) {
            return 'Same doctor: earliest available slot with the original doctor after the absence.';
        }
        if (rule == ReschedulingModels.Rule.MORNING) {
            return 'Morning: earliest available morning slot with an eligible doctor.';
        }
        if (rule == ReschedulingModels.Rule.EARLIEST_AVAILABLE) {
            return 'Earliest available: earliest suitable slot with an eligible doctor.';
        }
        return 'No preference: earliest available slot with the original doctor after the absence.';
    }
}
