/**
 * Builds isolated, synthetic scheduling data for tests. Every record is created
 * inside the test transaction and rolled back; all names carry the ZZTEST
 * prefix and every date is in July 2031.
 */
@IsTest
public with sharing class TestDataFactory {

    public static final String DOCTOR_PREFIX = 'ZZTEST Dr ';
    public static final String ALPHA = DOCTOR_PREFIX + 'Alpha';
    public static final String BETA = DOCTOR_PREFIX + 'Beta';
    public static final String GAMMA = DOCTOR_PREFIX + 'Gamma';
    public static final String TIME_ZONE = 'America/Los_Angeles';

    /** The absence day (Monday 14 July 2031) and the absence window, 08:00 to 17:00 Pacific. */
    public static final Date ABSENCE_DATE = Date.newInstance(2031, 7, 14);
    public static final Datetime ABSENCE_START = Datetime.newInstanceGmt(2031, 7, 14, 15, 0, 0);
    public static final Datetime ABSENCE_END = Datetime.newInstanceGmt(2031, 7, 15, 0, 0, 0);

    /** Ids created by createWorld. */
    public class World {
        public Id territoryId;
        public Id workTypeId;
        public Id alphaId;
        public Id betaId;
        public Id gammaId;
    }

    /**
     * Creates a territory with three doctors (Alpha, Beta, Gamma), a 30-minute
     * work type, and a full-day absence for Alpha on the absence date.
     * @return The ids of what was created
     */
    public static World createWorld() {
        World world = new World();
        OperatingHours hours = new OperatingHours(Name = 'ZZTEST Hours', TimeZone = TIME_ZONE);
        insert hours;
        ServiceTerritory territory = new ServiceTerritory(
            Name = 'ZZTEST Territory', OperatingHoursId = hours.Id, IsActive = true
        );
        insert territory;
        world.territoryId = territory.Id;

        WorkType workType = new WorkType(
            Name = 'ZZTEST Follow-up', DurationType = 'Minutes', EstimatedDuration = 30
        );
        insert workType;
        world.workTypeId = workType.Id;

        List<User> users = createUsers(3);
        List<ServiceResource> resources = new List<ServiceResource>{
            new ServiceResource(Name = ALPHA, ResourceType = 'T', IsActive = true, RelatedRecordId = users[0].Id),
            new ServiceResource(Name = BETA, ResourceType = 'T', IsActive = true, RelatedRecordId = users[1].Id),
            new ServiceResource(Name = GAMMA, ResourceType = 'T', IsActive = true, RelatedRecordId = users[2].Id)
        };
        insert resources;
        world.alphaId = resources[0].Id;
        world.betaId = resources[1].Id;
        world.gammaId = resources[2].Id;

        List<ServiceTerritoryMember> members = new List<ServiceTerritoryMember>();
        for (ServiceResource resource : resources) {
            members.add(new ServiceTerritoryMember(
                ServiceResourceId = resource.Id,
                ServiceTerritoryId = territory.Id,
                TerritoryType = 'P',
                EffectiveStartDate = Datetime.now().addDays(-30)
            ));
        }
        insert members;

        insert new ResourceAbsence(
            ResourceId = world.alphaId, Type = 'Vacation', Start = ABSENCE_START, End = ABSENCE_END
        );
        return world;
    }

    /**
     * @param count Number of users
     * @return Inserted Standard Users with unique usernames
     */
    public static List<User> createUsers(Integer count) {
        return createUsers(count, 'Standard User');
    }

    /**
     * @param count Number of users
     * @param profileName Profile to give them
     * @return Inserted users with unique usernames
     */
    public static List<User> createUsers(Integer count, String profileName) {
        Id profileId = [SELECT Id FROM Profile WHERE Name = :profileName LIMIT 1].Id;
        String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', 'n');
        List<User> users = new List<User>();
        for (Integer i = 0; i < count; i++) {
            users.add(new User(
                FirstName = 'ZZTEST', LastName = 'User' + i, Alias = 'zzt' + i,
                Email = 'zztest' + i + '@example.com',
                Username = 'zztest' + i + '.' + unique + '@example.com.test',
                ProfileId = profileId, TimeZoneSidKey = TIME_ZONE, LocaleSidKey = 'en_US',
                EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US'
            ));
        }
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert users;
        }
        return users;
    }

    /**
     * @param lastName Patient last name (prefixed ZZTEST)
     * @param prefs Account field API name to value; may be null
     * @param doInsert Whether to insert
     * @return A person account
     */
    public static Account createPatient(String lastName, Map<String, Object> prefs, Boolean doInsert) {
        Account patient = new Account(RecordTypeId = getPersonRecordTypeId(), FirstName = 'ZZTEST', LastName = lastName);
        if (prefs != null) {
            for (String field : prefs.keySet()) {
                patient.put(field, prefs.get(field));
            }
        }
        if (doInsert) {
            insert patient;
        }
        return patient;
    }

    private static Id personRecordTypeId;

    private static Id getPersonRecordTypeId() {
        if (personRecordTypeId == null) {
            personRecordTypeId = [
                SELECT Id FROM RecordType WHERE SObjectType = 'Account' AND IsPersonType = TRUE LIMIT 1
            ].Id;
        }
        return personRecordTypeId;
    }

    /**
     * Inserts an appointment assigned to a doctor.
     * @param accountId Patient account
     * @param doctorId Assigned doctor
     * @param startTime Scheduled start
     * @param world Territory and work type
     * @param status Appointment status
     * @return The appointment
     */
    public static ServiceAppointment createAppointment(
        Id accountId, Id doctorId, Datetime startTime, World world, String status
    ) {
        List<ServiceAppointment> appointments = createAppointments(
            new List<Id>{ accountId }, doctorId, new List<Datetime>{ startTime }, world, status
        );
        return appointments[0];
    }

    /**
     * Bulk-inserts appointments (one per account) and assigns them all to a doctor.
     * @param accountIds Patient accounts
     * @param doctorId Assigned doctor
     * @param startTimes Scheduled start per appointment
     * @param world Territory and work type
     * @param status Appointment status
     * @return The inserted appointments
     */
    public static List<ServiceAppointment> createAppointments(
        List<Id> accountIds, Id doctorId, List<Datetime> startTimes, World world, String status
    ) {
        List<ServiceAppointment> appointments = new List<ServiceAppointment>();
        for (Integer i = 0; i < accountIds.size(); i++) {
            appointments.add(new ServiceAppointment(
                ParentRecordId = accountIds[i],
                Status = status,
                EarliestStartTime = startTimes[i],
                DueDate = startTimes[i].addMinutes(30),
                SchedStartTime = startTimes[i],
                SchedEndTime = startTimes[i].addMinutes(30),
                DurationType = 'Minutes',
                Duration = 30,
                ServiceTerritoryId = world.territoryId,
                WorkTypeId = world.workTypeId
            ));
        }
        insert appointments;
        List<AssignedResource> assignments = new List<AssignedResource>();
        for (ServiceAppointment appointment : appointments) {
            assignments.add(new AssignedResource(
                ServiceAppointmentId = appointment.Id, ServiceResourceId = doctorId
            ));
        }
        insert assignments;
        return appointments;
    }

    /**
     * @param name Resource name
     * @return The inserted active resource with its own user
     */
    public static ServiceResource createResource(String name) {
        User user = createUsers(1)[0];
        ServiceResource resource = new ServiceResource(
            Name = name, ResourceType = 'T', IsActive = true, RelatedRecordId = user.Id
        );
        insert resource;
        return resource;
    }
}
