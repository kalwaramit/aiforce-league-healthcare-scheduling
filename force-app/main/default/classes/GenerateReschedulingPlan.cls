/**
 * Invocable action that proposes replacement appointments for the patients of a
 * doctor who is absent on a given date. Read-only: it never inserts, updates or
 * deletes any record, and it never changes or reschedules an appointment.
 *
 * Callable from Flow and Agentforce. Bulk-safe: each request is one element of
 * the input list, all SOQL is collected across the whole list, and slot lookups
 * are cached and capped per transaction.
 *
 * Security: with sharing; every query uses WITH USER_MODE (see
 * ReschedulingSelector), so object permissions, field-level security and
 * record sharing of the running user apply. Patients the user cannot see are
 * left out of the plan entirely.
 */
public with sharing class GenerateReschedulingPlan {

    public static final String STATUS_RECOMMENDED = 'RECOMMENDED';
    public static final String STATUS_MANUAL_REVIEW = 'MANUAL_REVIEW';

    @TestVisible
    private static final Integer MAX_SLOT_CALLS = 90;
    private static final Integer SEARCH_WINDOW_DAYS = 14;
    private static final Integer MILLIS_PER_SECOND = 1000;
    private static final String DEFAULT_TIME_ZONE = 'GMT';

    /** Replaced by tests; null means the Salesforce Scheduler provider is used. */
    @TestVisible
    private static ISchedulingSlotProvider slotProvider;

    // ─── Invocable Method ────────────────────────────────────────────────

    /**
     * @param requests One request per doctor/date pair
     * @return One response per request, in the same order
     */
    @InvocableMethod(
        label='Generate Rescheduling Plan'
        description='Proposes replacement appointments for a doctor\'s patients on a day of absence. Read-only.'
        category='Scheduling'
        callout=true
    )
    public static List<Response> generate(List<Request> requests) {
        List<Response> responses = new List<Response>();
        if (requests == null || requests.isEmpty()) {
            return responses;
        }
        List<Work> works = new List<Work>();
        for (Integer i = 0; i < requests.size(); i++) {
            Work work = new Work();
            work.request = requests[i];
            work.response = new Response();
            works.add(work);
            responses.add(work.response);
        }
        try {
            new Planning(new ReschedulingSelector()).run(works);
        } catch (System.QueryException e) {
            failAllPending(works, 'UNAUTHORIZED',
                'The running user lacks access to data needed for the plan.');
        } catch (Exception e) {
            failAllPending(works, e.getTypeName(), e.getMessage());
        }
        return responses;
    }

    private static void failAllPending(List<Work> works, String errorType, String message) {
        for (Work work : works) {
            if (work.response.isSuccess == null) {
                fail(work.response, errorType, message);
            }
        }
    }

    private static void fail(Response response, String errorType, String message) {
        response.isSuccess = false;
        response.errorType = errorType;
        response.errorMessage = message;
        response.recommendations = new List<Recommendation>();
        response.affectedCount = 0;
    }

    // ─── Working state ───────────────────────────────────────────────────

    private class Work {
        Request request;
        Response response;
        Id doctorId;
        String doctorName;
        String timeZoneId = DEFAULT_TIME_ZONE;
        Datetime dayStart;
        Datetime dayEnd;
        Datetime absenceStart;
        Datetime absenceEnd;
        Set<Id> territoryIds = new Set<Id>();
        List<ReschedulingModels.AffectedAppointment> appointments =
            new List<ReschedulingModels.AffectedAppointment>();
        ReschedulingPlanner.Context context = new ReschedulingPlanner.Context();
    }

    // ─── Orchestration ───────────────────────────────────────────────────

    private class Planning {
        private final ReschedulingSelector selector;
        private final Map<String, List<ReschedulingModels.Slot>> slotCache =
            new Map<String, List<ReschedulingModels.Slot>>();
        private final Set<String> failedSearches = new Set<String>();
        private Integer slotCalls = 0;
        private ISchedulingSlotProvider provider;
        private Map<Id, ReschedulingModels.Doctor> peers = new Map<Id, ReschedulingModels.Doctor>();
        private Map<Id, String> timeZoneByDoctor = new Map<Id, String>();

        Planning(ReschedulingSelector selector) {
            this.selector = selector;
        }

        void run(List<Work> works) {
            resolveDoctors(works);
            List<Work> active = pending(works);
            if (active.isEmpty()) {
                return;
            }
            loadPeers(active);
            setDayWindows(active);
            attachAbsencesAndAppointments(active);
            active = pending(works);
            if (active.isEmpty()) {
                return;
            }
            attachPreferences(active);
            attachEligibilityData(active);
            for (Work work : active) {
                fetchSlots(work);
                finish(work);
            }
        }

        private List<Work> pending(List<Work> works) {
            List<Work> result = new List<Work>();
            for (Work work : works) {
                if (work.response.isSuccess == null) {
                    result.add(work);
                }
            }
            return result;
        }

        // Step 1: validate inputs and resolve exactly one active doctor per name.
        private void resolveDoctors(List<Work> works) {
            Set<String> names = new Set<String>();
            for (Work work : works) {
                String name = work.request?.doctorName?.trim();
                if (String.isBlank(name) || work.request.appointmentDate == null) {
                    fail(work.response, 'INVALID_INPUT', 'Doctor name and appointment date are required.');
                } else {
                    names.add(name);
                }
            }
            Map<String, List<ServiceResource>> resourcesByName = new Map<String, List<ServiceResource>>();
            for (ServiceResource resource : selector.getActiveResourcesByName(names)) {
                String key = resource.Name.toLowerCase();
                if (!resourcesByName.containsKey(key)) {
                    resourcesByName.put(key, new List<ServiceResource>());
                }
                resourcesByName.get(key).add(resource);
            }
            for (Work work : works) {
                if (work.response.isSuccess != null) {
                    continue;
                }
                List<ServiceResource> matches = resourcesByName.get(work.request.doctorName.trim().toLowerCase());
                if (matches == null || matches.isEmpty()) {
                    fail(work.response, 'DOCTOR_NOT_FOUND', 'No active doctor matches the name provided.');
                } else if (matches.size() > 1) {
                    fail(work.response, 'AMBIGUOUS_DOCTOR',
                        'More than one active doctor matches the name provided. No plan was generated.');
                } else {
                    work.doctorId = matches[0].Id;
                    work.doctorName = matches[0].Name;
                }
            }
        }

        // Step 2: territories, time zones and colleagues who could take over.
        private void loadPeers(List<Work> active) {
            Set<Id> doctorIds = new Set<Id>();
            for (Work work : active) {
                doctorIds.add(work.doctorId);
            }
            Datetime now = Datetime.now();
            List<ServiceTerritoryMember> members = selector.getTerritoryPeers(doctorIds);
            for (ServiceTerritoryMember member : members) {
                if (member.EffectiveEndDate != null && member.EffectiveEndDate < now) {
                    continue;
                }
                if (!peers.containsKey(member.ServiceResourceId)) {
                    ReschedulingModels.Doctor doctor = new ReschedulingModels.Doctor();
                    doctor.id = member.ServiceResourceId;
                    doctor.name = member.ServiceResource.Name;
                    peers.put(doctor.id, doctor);
                }
                peers.get(member.ServiceResourceId).territoryIds.add(member.ServiceTerritoryId);
                String zone = member.ServiceTerritory?.OperatingHours?.TimeZone;
                if (doctorIds.contains(member.ServiceResourceId) && String.isNotBlank(zone)
                    && !timeZoneByDoctor.containsKey(member.ServiceResourceId)) {
                    timeZoneByDoctor.put(member.ServiceResourceId, zone);
                }
            }
            for (Work work : active) {
                ReschedulingModels.Doctor self = peers.get(work.doctorId);
                if (self != null) {
                    work.territoryIds = self.territoryIds;
                }
                work.timeZoneId = timeZoneByDoctor.containsKey(work.doctorId)
                    ? timeZoneByDoctor.get(work.doctorId)
                    : UserInfo.getTimeZone().getID();
            }
        }

        // Step 3: the requested date, as a day in the territory's time zone.
        private void setDayWindows(List<Work> active) {
            for (Work work : active) {
                work.dayStart = localMidnight(work.request.appointmentDate, work.timeZoneId);
                work.dayEnd = localMidnight(work.request.appointmentDate.addDays(1), work.timeZoneId);
            }
        }

        // Step 4: the absence on that day and the active appointments it affects.
        private void attachAbsencesAndAppointments(List<Work> active) {
            Set<Id> doctorIds = new Set<Id>();
            Datetime earliest = active[0].dayStart;
            Datetime latest = active[0].dayEnd;
            for (Work work : active) {
                doctorIds.add(work.doctorId);
                earliest = work.dayStart < earliest ? work.dayStart : earliest;
                latest = work.dayEnd > latest ? work.dayEnd : latest;
            }
            List<ResourceAbsence> absences = selector.getAbsences(doctorIds, earliest, latest);
            List<AssignedResource> assignments = selector.getActiveAssignments(doctorIds, earliest, latest);

            for (Work work : active) {
                for (ResourceAbsence absence : absences) {
                    if (absence.ResourceId != work.doctorId || absence.Start >= work.dayEnd || absence.End <= work.dayStart) {
                        continue;
                    }
                    work.absenceStart = work.absenceStart == null || absence.Start < work.absenceStart
                        ? absence.Start : work.absenceStart;
                    work.absenceEnd = work.absenceEnd == null || absence.End > work.absenceEnd
                        ? absence.End : work.absenceEnd;
                }
                if (work.absenceStart == null) {
                    fail(work.response, 'NO_ABSENCE_FOUND', 'The doctor has no recorded absence on that date.');
                    continue;
                }
                for (AssignedResource assignment : assignments) {
                    ServiceAppointment appointment = assignment.ServiceAppointment;
                    if (assignment.ServiceResourceId != work.doctorId || appointment == null
                        || appointment.SchedStartTime == null || appointment.SchedEndTime == null
                        || appointment.SchedStartTime >= work.dayEnd || appointment.SchedEndTime <= work.dayStart
                        || appointment.SchedStartTime >= work.absenceEnd || appointment.SchedEndTime <= work.absenceStart) {
                        continue;
                    }
                    work.appointments.add(toAffected(appointment));
                }
            }
        }

        private ReschedulingModels.AffectedAppointment toAffected(ServiceAppointment appointment) {
            ReschedulingModels.AffectedAppointment affected = new ReschedulingModels.AffectedAppointment();
            affected.appointmentId = appointment.Id;
            affected.appointmentNumber = appointment.AppointmentNumber;
            affected.accountId = appointment.AccountId;
            affected.startTime = appointment.SchedStartTime;
            affected.endTime = appointment.SchedEndTime;
            affected.workTypeId = appointment.WorkTypeId;
            affected.territoryId = appointment.ServiceTerritoryId;
            affected.durationMinutes = minutes(appointment);
            return affected;
        }

        private Integer minutes(ServiceAppointment appointment) {
            Decimal duration = appointment.WorkType?.EstimatedDuration;
            if (duration == null) {
                return null;
            }
            Boolean inHours = appointment.WorkType.DurationType == 'Hours';
            return Integer.valueOf(inHours ? duration * 60 : duration);
        }

        // Step 5: patient names and preferences; unseen patients are dropped.
        private void attachPreferences(List<Work> active) {
            Set<Id> accountIds = new Set<Id>();
            for (Work work : active) {
                for (ReschedulingModels.AffectedAppointment appointment : work.appointments) {
                    if (appointment.accountId != null) {
                        accountIds.add(appointment.accountId);
                    }
                }
            }
            Map<Id, Account> visible = new Map<Id, Account>(selector.getPatients(accountIds));
            for (Work work : active) {
                List<ReschedulingModels.AffectedAppointment> kept = new List<ReschedulingModels.AffectedAppointment>();
                for (ReschedulingModels.AffectedAppointment appointment : work.appointments) {
                    Account patient = visible.get(appointment.accountId);
                    if (patient == null) {
                        continue;
                    }
                    appointment.patientName = patient.Name;
                    appointment.prefs = toPreferences(patient);
                    kept.add(appointment);
                }
                work.appointments = kept;
            }
        }

        private ReschedulingModels.Preferences toPreferences(Account patient) {
            ReschedulingModels.Preferences prefs = new ReschedulingModels.Preferences();
            prefs.providerId = patient.Preferred_Provider__pc;
            prefs.timeOfDay = patient.Preferred_Time_of_Day__pc;
            prefs.gender = patient.Preferred_Provider_Gender__pc;
            prefs.contactMethod = patient.Preferred_Contact_Method__pc;
            if (String.isNotBlank(patient.Preferred_Days__pc)) {
                prefs.days = new Set<String>(patient.Preferred_Days__pc.split(';'));
            }
            return prefs;
        }

        // Step 6: skills needed by the work types and held by candidate doctors.
        private void attachEligibilityData(List<Work> active) {
            Set<Id> workTypeIds = new Set<Id>();
            for (Work work : active) {
                for (ReschedulingModels.AffectedAppointment appointment : work.appointments) {
                    if (appointment.workTypeId != null) {
                        workTypeIds.add(appointment.workTypeId);
                    }
                }
            }
            Map<Id, Set<Id>> requiredByWorkType = new Map<Id, Set<Id>>();
            for (SkillRequirement requirement : selector.getSkillRequirements(workTypeIds)) {
                if (!requiredByWorkType.containsKey(requirement.RelatedRecordId)) {
                    requiredByWorkType.put(requirement.RelatedRecordId, new Set<Id>());
                }
                requiredByWorkType.get(requirement.RelatedRecordId).add(requirement.SkillId);
            }
            for (ServiceResourceSkill skill : selector.getResourceSkills(peers.keySet())) {
                peers.get(skill.ServiceResourceId)?.skillIds.add(skill.SkillId);
            }
            for (Work work : active) {
                work.context.absentDoctorId = work.doctorId;
                work.context.absenceEnd = work.absenceEnd;
                work.context.timeZoneId = work.timeZoneId;
                work.context.requiredSkillsByWorkType = requiredByWorkType;
                for (ReschedulingModels.Doctor doctor : peers.values()) {
                    if (shares(doctor.territoryIds, work.territoryIds)) {
                        work.context.doctorsById.put(doctor.id, doctor);
                    }
                }
            }
        }

        private Boolean shares(Set<Id> left, Set<Id> right) {
            for (Id value : left) {
                if (right.contains(value)) {
                    return true;
                }
            }
            return false;
        }

        // Step 7: ask the scheduler for slots, once per work type, territory and doctor.
        private void fetchSlots(Work work) {
            Datetime windowEnd = work.absenceEnd.addDays(SEARCH_WINDOW_DAYS);
            for (ReschedulingModels.AffectedAppointment appointment : work.appointments) {
                Id workTypeId = appointment.workTypeId;
                if (workTypeId == null || appointment.territoryId == null
                    || work.context.slotsByWorkType.containsKey(workTypeId)
                    || work.context.unavailableWorkTypes.contains(workTypeId)
                    || work.context.limitedWorkTypes.contains(workTypeId)) {
                    continue;
                }
                List<ReschedulingModels.Slot> collected = new List<ReschedulingModels.Slot>();
                for (ReschedulingModels.Doctor doctor : work.context.doctorsById.values()) {
                    if (!doctor.territoryIds.contains(appointment.territoryId)) {
                        continue;
                    }
                    ReschedulingModels.SlotSearch search = new ReschedulingModels.SlotSearch();
                    search.workTypeId = workTypeId;
                    search.territoryId = appointment.territoryId;
                    search.doctorId = doctor.id;
                    search.windowStart = work.absenceEnd;
                    search.windowEnd = windowEnd;
                    String key = String.valueOf(search.workTypeId) + search.territoryId + search.doctorId
                        + search.windowStart.getTime() + search.windowEnd.getTime();
                    if (failedSearches.contains(key)) {
                        work.context.unavailableWorkTypes.add(workTypeId);
                        break;
                    }
                    if (!slotCache.containsKey(key)) {
                        if (slotCalls >= MAX_SLOT_CALLS) {
                            work.context.limitedWorkTypes.add(workTypeId);
                            break;
                        }
                        slotCalls++;
                        try {
                            slotCache.put(key, getProvider().findSlots(search));
                        } catch (Exception e) {
                            failedSearches.add(key);
                            work.context.unavailableWorkTypes.add(workTypeId);
                            break;
                        }
                    }
                    collected.addAll(slotCache.get(key));
                }
                if (!work.context.unavailableWorkTypes.contains(workTypeId)
                    && !work.context.limitedWorkTypes.contains(workTypeId)) {
                    work.context.slotsByWorkType.put(workTypeId, collected);
                }
            }
        }

        private ISchedulingSlotProvider getProvider() {
            if (provider == null) {
                provider = slotProvider != null
                    ? slotProvider
                    : (ISchedulingSlotProvider) new SchedulerRestSlotProvider(selector.getDefaultSchedulingPolicyId());
            }
            return provider;
        }

        // Step 8: plan and build the response.
        private void finish(Work work) {
            work.context.appointments = work.appointments;
            Map<Id, ReschedulingModels.AffectedAppointment> appointmentsById =
                new Map<Id, ReschedulingModels.AffectedAppointment>();
            for (ReschedulingModels.AffectedAppointment appointment : work.appointments) {
                appointmentsById.put(appointment.appointmentId, appointment);
            }
            Response response = work.response;
            response.isSuccess = true;
            response.doctorName = work.doctorName;
            response.doctorId = work.doctorId;
            response.absenceDate = work.request.appointmentDate;
            response.affectedCount = work.appointments.size();
            response.recommendations = new List<Recommendation>();
            for (ReschedulingModels.Decision decision : ReschedulingPlanner.plan(work.context)) {
                response.recommendations.add(
                    toRecommendation(decision, appointmentsById.get(decision.appointmentId), work.context)
                );
            }
        }

        private Recommendation toRecommendation(
            ReschedulingModels.Decision decision,
            ReschedulingModels.AffectedAppointment appointment,
            ReschedulingPlanner.Context context
        ) {
            Recommendation item = new Recommendation();
            item.appointmentId = appointment.appointmentId;
            item.appointmentNumber = appointment.appointmentNumber;
            item.patientName = appointment.patientName;
            item.patientAccountId = appointment.accountId;
            item.originalStart = appointment.startTime;
            item.originalEnd = appointment.endTime;
            item.preference = ReschedulingPlanner.summarize(appointment.prefs);
            item.ruleApplied = decision.rule.name();
            item.reason = decision.reasonText;
            item.reasonCode = decision.reasonCode;
            item.status = decision.recommended ? STATUS_RECOMMENDED : STATUS_MANUAL_REVIEW;
            if (decision.recommended) {
                item.recommendedDoctorId = decision.doctorId;
                item.recommendedDoctorName = context.doctorsById.get(decision.doctorId).name;
                item.recommendedStart = decision.startTime;
                item.recommendedEnd = decision.endTime;
            }
            return item;
        }

        private Datetime localMidnight(Date day, String timeZoneId) {
            Datetime gmtMidnight = Datetime.newInstanceGmt(day, Time.newInstance(0, 0, 0, 0));
            TimeZone zone = TimeZone.getTimeZone(timeZoneId);
            Datetime guess = gmtMidnight.addSeconds(-(zone.getOffset(gmtMidnight) / MILLIS_PER_SECOND));
            return gmtMidnight.addSeconds(-(zone.getOffset(guess) / MILLIS_PER_SECOND));
        }
    }

    // ─── Request / Response DTOs ─────────────────────────────────────────

    /** Input from the calling Flow. */
    public class Request {
        @InvocableVariable(label='Doctor Name' description='Exact name of the active doctor (ServiceResource)' required=true)
        public String doctorName;

        @InvocableVariable(label='Appointment Date' description='The day of the absence, in the doctor\'s territory time zone' required=true)
        public Date appointmentDate;
    }

    /** One proposed (or flagged) appointment. */
    public class Recommendation {
        @InvocableVariable(label='Appointment Id')
        public Id appointmentId;
        @InvocableVariable(label='Appointment Number')
        public String appointmentNumber;
        @InvocableVariable(label='Patient Name')
        public String patientName;
        @InvocableVariable(label='Patient Account Id')
        public Id patientAccountId;
        @InvocableVariable(label='Original Start')
        public Datetime originalStart;
        @InvocableVariable(label='Original End')
        public Datetime originalEnd;
        @InvocableVariable(label='Patient Preference')
        public String preference;
        @InvocableVariable(label='Rule Applied')
        public String ruleApplied;
        @InvocableVariable(label='Recommended Doctor')
        public String recommendedDoctorName;
        @InvocableVariable(label='Recommended Doctor Record Id')
        public Id recommendedDoctorId;
        @InvocableVariable(label='Recommended Start')
        public Datetime recommendedStart;
        @InvocableVariable(label='Recommended End')
        public Datetime recommendedEnd;
        @InvocableVariable(label='Reason')
        public String reason;
        @InvocableVariable(label='Reason Code')
        public String reasonCode;
        @InvocableVariable(label='Recommendation Status' description='RECOMMENDED or MANUAL_REVIEW')
        public String status;
    }

    /** Output returned to the calling Flow. */
    public class Response {
        @InvocableVariable(label='Success')
        public Boolean isSuccess;
        @InvocableVariable(label='Error Message')
        public String errorMessage;
        @InvocableVariable(label='Error Type')
        public String errorType;
        @InvocableVariable(label='Doctor Name')
        public String doctorName;
        @InvocableVariable(label='Doctor Record Id')
        public Id doctorId;
        @InvocableVariable(label='Absence Date')
        public Date absenceDate;
        @InvocableVariable(label='Affected Appointment Count')
        public Integer affectedCount;
        @InvocableVariable(label='Recommendations')
        public List<Recommendation> recommendations;
    }
}
