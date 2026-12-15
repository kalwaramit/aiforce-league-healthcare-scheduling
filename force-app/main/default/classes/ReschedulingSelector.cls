/**
 * All SOQL for GenerateReschedulingPlan. Every query runs in user mode so
 * object permissions, field-level security and sharing of the running user
 * are enforced. Read-only: no DML.
 */
public inherited sharing class ReschedulingSelector {

    private static final List<String> ACTIVE_STATUS_CATEGORIES = new List<String>{
        'Scheduled', 'Dispatched', 'InProgress'
    };
    private static final String DEFAULT_POLICY_DEVELOPER_NAME = 'default_appointment_scheduling_policy';

    /**
     * @param names Doctor names (exact match, case-insensitive)
     * @return Active service resources with those names
     */
    public List<ServiceResource> getActiveResourcesByName(Set<String> names) {
        if (names == null || names.isEmpty()) {
            return new List<ServiceResource>();
        }
        return [
            SELECT Id, Name
            FROM ServiceResource
            WHERE Name IN :names AND IsActive = TRUE
            WITH USER_MODE
            LIMIT 200
        ];
    }

    /**
     * @param doctorIds Absent doctors
     * @return Territory members for every territory those doctors belong to
     */
    public List<ServiceTerritoryMember> getTerritoryPeers(Set<Id> doctorIds) {
        if (doctorIds == null || doctorIds.isEmpty()) {
            return new List<ServiceTerritoryMember>();
        }
        Set<Id> territoryIds = new Set<Id>();
        for (ServiceTerritoryMember own : [
            SELECT ServiceTerritoryId
            FROM ServiceTerritoryMember
            WHERE ServiceResourceId IN :doctorIds
            WITH USER_MODE
            LIMIT 2000
        ]) {
            territoryIds.add(own.ServiceTerritoryId);
        }
        if (territoryIds.isEmpty()) {
            return new List<ServiceTerritoryMember>();
        }
        return [
            SELECT ServiceResourceId, ServiceResource.Name, ServiceResource.IsActive,
                ServiceTerritoryId, ServiceTerritory.OperatingHours.TimeZone,
                EffectiveStartDate, EffectiveEndDate
            FROM ServiceTerritoryMember
            WHERE ServiceTerritoryId IN :territoryIds AND ServiceResource.IsActive = TRUE
            WITH USER_MODE
            LIMIT 2000
        ];
    }

    /**
     * @param doctorIds Doctors to check
     * @param windowStart Earliest instant of interest
     * @param windowEnd Latest instant of interest
     * @return Absences overlapping the window
     */
    public List<ResourceAbsence> getAbsences(Set<Id> doctorIds, Datetime windowStart, Datetime windowEnd) {
        if (doctorIds == null || doctorIds.isEmpty()) {
            return new List<ResourceAbsence>();
        }
        return [
            SELECT Id, ResourceId, Start, End
            FROM ResourceAbsence
            WHERE ResourceId IN :doctorIds AND Start < :windowEnd AND End > :windowStart
            WITH USER_MODE
            LIMIT 2000
        ];
    }

    /**
     * @param doctorIds Doctors whose appointments are wanted
     * @param windowStart Earliest instant of interest
     * @param windowEnd Latest instant of interest
     * @return Assignments to active appointments overlapping the window
     */
    public List<AssignedResource> getActiveAssignments(Set<Id> doctorIds, Datetime windowStart, Datetime windowEnd) {
        if (doctorIds == null || doctorIds.isEmpty()) {
            return new List<AssignedResource>();
        }
        return [
            SELECT ServiceResourceId, ServiceAppointmentId,
                ServiceAppointment.AppointmentNumber, ServiceAppointment.SchedStartTime,
                ServiceAppointment.SchedEndTime, ServiceAppointment.AccountId,
                ServiceAppointment.WorkTypeId, ServiceAppointment.ServiceTerritoryId,
                ServiceAppointment.WorkType.EstimatedDuration, ServiceAppointment.WorkType.DurationType
            FROM AssignedResource
            WHERE ServiceResourceId IN :doctorIds
                AND ServiceAppointment.StatusCategory IN :ACTIVE_STATUS_CATEGORIES
                AND ServiceAppointment.SchedStartTime < :windowEnd
                AND ServiceAppointment.SchedEndTime > :windowStart
            WITH USER_MODE
            LIMIT 5000
        ];
    }

    /**
     * @param accountIds Patient accounts
     * @return Visible patient accounts with scheduling preferences
     */
    public List<Account> getPatients(Set<Id> accountIds) {
        if (accountIds == null || accountIds.isEmpty()) {
            return new List<Account>();
        }
        return [
            SELECT Id, Name, Preferred_Provider__pc, Preferred_Days__pc, Preferred_Time_of_Day__pc,
                Preferred_Provider_Gender__pc, Preferred_Contact_Method__pc
            FROM Account
            WHERE Id IN :accountIds
            WITH USER_MODE
            LIMIT 5000
        ];
    }

    /**
     * @param workTypeIds Work types in use
     * @return Skill requirements of those work types
     */
    public List<SkillRequirement> getSkillRequirements(Set<Id> workTypeIds) {
        if (workTypeIds == null || workTypeIds.isEmpty()) {
            return new List<SkillRequirement>();
        }
        return [
            SELECT RelatedRecordId, SkillId
            FROM SkillRequirement
            WHERE RelatedRecordId IN :workTypeIds
            WITH USER_MODE
            LIMIT 2000
        ];
    }

    /**
     * @param doctorIds Candidate doctors
     * @return Skills held by those doctors
     */
    public List<ServiceResourceSkill> getResourceSkills(Set<Id> doctorIds) {
        if (doctorIds == null || doctorIds.isEmpty()) {
            return new List<ServiceResourceSkill>();
        }
        return [
            SELECT ServiceResourceId, SkillId
            FROM ServiceResourceSkill
            WHERE ServiceResourceId IN :doctorIds
            WITH USER_MODE
            LIMIT 2000
        ];
    }

    /**
     * @return Id of the default appointment scheduling policy, or null if none is visible
     */
    public Id getDefaultSchedulingPolicyId() {
        List<AppointmentSchedulingPolicy> policies = [
            SELECT Id
            FROM AppointmentSchedulingPolicy
            WHERE DeveloperName = :DEFAULT_POLICY_DEVELOPER_NAME
            WITH USER_MODE
            LIMIT 1
        ];
        return policies.isEmpty() ? null : policies[0].Id;
    }
}
