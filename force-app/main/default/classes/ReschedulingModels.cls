/**
 * Plain data containers shared by the rescheduling-plan classes.
 * Holds no logic, no SOQL and no DML.
 */
public inherited sharing class ReschedulingModels {

    /** The four patient preference rules, plus the manual-review outcome. */
    public enum Rule { SAME_DOCTOR, MORNING, EARLIEST_AVAILABLE, NO_PREFERENCE }

    /** A request to the slot provider for one work type and one doctor. */
    public class SlotSearch {
        public Id workTypeId;
        public Id territoryId;
        public Id doctorId;
        public Datetime windowStart;
        public Datetime windowEnd;
    }

    /** One bookable slot returned by the slot provider. */
    public class Slot {
        public Id doctorId;
        public Id territoryId;
        public Datetime startTime;
        public Datetime endTime;
    }

    /** Appointment preferences read from the patient's Account. */
    public class Preferences {
        public Id providerId;
        public Set<String> days = new Set<String>();
        public String timeOfDay;
        public String gender;
        public String contactMethod;
    }

    /** A doctor who may take over an appointment. */
    public class Doctor {
        public Id id;
        public String name;
        public Set<Id> territoryIds = new Set<Id>();
        public Set<Id> skillIds = new Set<Id>();
    }

    /** An active appointment that overlaps the absence. */
    public class AffectedAppointment {
        public Id appointmentId;
        public String appointmentNumber;
        public Id accountId;
        public String patientName;
        public Datetime startTime;
        public Datetime endTime;
        public Id workTypeId;
        public Integer durationMinutes;
        public Id territoryId;
        public Preferences prefs;
    }

    /** The planner's decision for one appointment. */
    public class Decision {
        public Id appointmentId;
        public Rule rule;
        public Boolean recommended = false;
        public Id doctorId;
        public Datetime startTime;
        public Datetime endTime;
        public String reasonCode;
        public String reasonText;
    }
}
