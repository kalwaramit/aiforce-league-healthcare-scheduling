/**
 * Tests the RegisterDoctorAbsence flow end to end through Flow.Interview.
 * All data is synthetic (ZZTEST doctors, July 2031) and rolled back. The test
 * windows (20 and 21 July 2031) are separate from every real appointment date.
 */
@IsTest
private class RegisterDoctorAbsenceFlowTest {

    private static final Datetime START_TIME = Datetime.newInstanceGmt(2031, 7, 20, 16, 0, 0);
    private static final Datetime END_TIME = Datetime.newInstanceGmt(2031, 7, 20, 20, 0, 0);

    @TestSetup
    static void setup() {
        TestDataFactory.createWorld();
    }

    @IsTest
    static void shouldCreateAbsence_WhenInputsAreValid() {
        Id alphaId = alphaId();

        Flow.Interview result = run(TestDataFactory.ALPHA, START_TIME, END_TIME, 'Medical');

        Assert.areEqual('CREATED', status(result), 'A new absence is created');
        Id absenceId = (Id) result.getVariableValue('AbsenceId');
        Assert.isNotNull(absenceId, 'The new absence id is returned');
        ResourceAbsence saved = [SELECT ResourceId, Start, End, Type FROM ResourceAbsence WHERE Id = :absenceId];
        Assert.areEqual(alphaId, saved.ResourceId, 'Saved for the matched doctor');
        Assert.areEqual(START_TIME, saved.Start, 'Start saved');
        Assert.areEqual(END_TIME, saved.End, 'End saved');
        Assert.areEqual('Medical', saved.Type, 'Type saved');
    }

    @IsTest
    static void shouldDefaultTypeToVacation_WhenTypeIsBlank() {
        Flow.Interview result = run(TestDataFactory.ALPHA, START_TIME, END_TIME, null);

        Id absenceId = (Id) result.getVariableValue('AbsenceId');
        Assert.areEqual('CREATED', status(result), 'Created');
        Assert.areEqual('Vacation', [SELECT Type FROM ResourceAbsence WHERE Id = :absenceId].Type, 'Default type');
    }

    @IsTest
    static void shouldMatchNameIgnoringCaseAndSpaces() {
        Flow.Interview result = run('  zztest dr alpha  ', START_TIME, END_TIME, null);

        Assert.areEqual('CREATED', status(result), 'The name is trimmed and case-insensitive');
    }

    @IsTest
    static void shouldReturnExistingAbsence_WhenRequestIsRepeated() {
        Flow.Interview first = run(TestDataFactory.ALPHA, START_TIME, END_TIME, 'Training');
        Id firstId = (Id) first.getVariableValue('AbsenceId');

        Flow.Interview second = run(TestDataFactory.ALPHA, START_TIME, END_TIME, 'Training');

        Assert.areEqual('CREATED', status(first), 'First call creates');
        Assert.areEqual('EXISTING', status(second), 'Repeat returns the existing absence');
        Assert.areEqual(firstId, (Id) second.getVariableValue('AbsenceId'), 'Same absence id');
        Assert.areEqual(1, countAbsences(START_TIME, END_TIME), 'No duplicate record was created');
    }

    @IsTest
    static void shouldReturnExistingAbsence_WhenOnlyTheTypeDiffers() {
        run(TestDataFactory.ALPHA, START_TIME, END_TIME, 'Training');

        Flow.Interview second = run(TestDataFactory.ALPHA, START_TIME, END_TIME, 'Meeting');

        Assert.areEqual('EXISTING', status(second), 'Same doctor and duration is a duplicate whatever the type');
        Assert.areEqual(1, countAbsences(START_TIME, END_TIME), 'Still one record');
    }

    @IsTest
    static void shouldCreateSecondAbsence_WhenDurationDiffers() {
        run(TestDataFactory.ALPHA, START_TIME, END_TIME, null);

        Flow.Interview second = run(TestDataFactory.ALPHA, START_TIME, END_TIME.addHours(1), null);

        Assert.areEqual('CREATED', status(second), 'A different duration is a different absence');
    }

    @IsTest
    static void shouldRejectAmbiguousName_WhenTwoActiveDoctorsShareIt() {
        TestDataFactory.createResource(TestDataFactory.ALPHA);

        Flow.Interview result = run(TestDataFactory.ALPHA, START_TIME, END_TIME, null);

        Assert.areEqual('AMBIGUOUS_DOCTOR', status(result), 'Never picks the first match');
        Assert.isNull(result.getVariableValue('AbsenceId'), 'No absence id');
        Assert.areEqual(0, countAbsences(START_TIME, END_TIME), 'Nothing was created for either doctor');
    }

    @IsTest
    static void shouldReturnDoctorNotFound_WhenNoActiveDoctorMatches() {
        update new ServiceResource(Id = alphaId(), IsActive = false);

        Flow.Interview inactive = run(TestDataFactory.ALPHA, START_TIME, END_TIME, null);
        Flow.Interview unknown = run('ZZTEST Dr Nobody', START_TIME, END_TIME, null);

        Assert.areEqual('DOCTOR_NOT_FOUND', status(inactive), 'Inactive doctors do not match');
        Assert.areEqual('DOCTOR_NOT_FOUND', status(unknown), 'Unknown names do not match');
        Assert.areEqual(0, countAbsences(START_TIME, END_TIME), 'Nothing created');
    }

    @IsTest
    static void shouldRejectInvalidInputs() {
        Assert.areEqual('INVALID_INPUT', status(run(TestDataFactory.ALPHA, END_TIME, START_TIME, null)), 'End before start');
        Assert.areEqual('INVALID_INPUT', status(run(TestDataFactory.ALPHA, START_TIME, START_TIME, null)), 'End equals start');
        Assert.areEqual('INVALID_INPUT', status(run('   ', START_TIME, END_TIME, null)), 'Blank name');
        Assert.areEqual('INVALID_INPUT', status(run(null, START_TIME, END_TIME, null)), 'Missing name');
        Assert.areEqual('INVALID_INPUT', status(run(TestDataFactory.ALPHA, null, END_TIME, null)), 'Missing start');
        Assert.areEqual('INVALID_INPUT', status(run(TestDataFactory.ALPHA, START_TIME, null, null)), 'Missing end');
        Assert.areEqual('INVALID_INPUT', status(run(TestDataFactory.ALPHA, START_TIME, END_TIME, 'Sabbatical')), 'Unknown type');
        Assert.areEqual(0, countAbsences(START_TIME, END_TIME), 'Invalid requests create nothing');
    }

    @IsTest
    static void shouldReturnUnauthorized_WhenUserCannotCreateAbsences() {
        User blocked = TestDataFactory.createUsers(1, 'Minimum Access - Salesforce')[0];
        System.runAs(new User(Id = UserInfo.getUserId())) {
            PermissionSet readOnly = new PermissionSet(Name = 'ZZTEST_ReadOnly' + blocked.Alias, Label = 'ZZTEST Read Only');
            insert readOnly;
            List<ObjectPermissions> permissions = new List<ObjectPermissions>();
            for (String objectName : new List<String>{ 'ServiceResource', 'ResourceAbsence' }) {
                permissions.add(new ObjectPermissions(
                    ParentId = readOnly.Id, SobjectType = objectName, PermissionsRead = true
                ));
            }
            Database.insert(permissions, false);
            insert new PermissionSetAssignment(AssigneeId = blocked.Id, PermissionSetId = readOnly.Id);
        }
        Flow.Interview result;

        System.runAs(blocked) {
            result = run(TestDataFactory.ALPHA, START_TIME, END_TIME, null);
        }

        Assert.areEqual('UNAUTHORIZED', status(result), 'Missing access is reported, not thrown');
        Assert.isNull(result.getVariableValue('AbsenceId'), 'No absence id');
        Assert.areEqual(0, countAbsences(START_TIME, END_TIME), 'Nothing was created');
    }

    @IsTest
    static void shouldNotChangeAnyAppointment() {
        TestDataFactory.World world = new TestDataFactory.World();
        world.territoryId = [SELECT Id FROM ServiceTerritory WHERE Name = 'ZZTEST Territory'].Id;
        world.workTypeId = [SELECT Id FROM WorkType WHERE Name = 'ZZTEST Follow-up'].Id;
        Account patient = TestDataFactory.createPatient('FlowPatient', null, true);
        TestDataFactory.createAppointment(patient.Id, alphaId(), START_TIME.addHours(1), world, 'Scheduled');
        String before = appointmentSnapshot();

        Flow.Interview result = run(TestDataFactory.ALPHA, START_TIME, END_TIME, null);

        Assert.areEqual('CREATED', status(result), 'The absence is registered');
        Assert.areEqual(before, appointmentSnapshot(), 'Appointments and assignments are untouched');
    }

    // ─── Helpers ─────────────────────────────────────────────────────────

    private static Flow.Interview run(String doctorName, Datetime startTime, Datetime endTime, String absenceType) {
        Map<String, Object> inputs = new Map<String, Object>{
            'DoctorName' => doctorName,
            'AbsenceStart' => startTime,
            'AbsenceEnd' => endTime,
            'AbsenceType' => absenceType
        };
        Flow.Interview interview = Flow.Interview.createInterview('RegisterDoctorAbsence', inputs);
        interview.start();
        return interview;
    }

    private static String status(Flow.Interview interview) {
        return (String) interview.getVariableValue('Status');
    }

    private static Id alphaId() {
        return [SELECT Id FROM ServiceResource WHERE Name = :TestDataFactory.ALPHA].Id;
    }

    private static Integer countAbsences(Datetime startTime, Datetime endTime) {
        return [SELECT COUNT() FROM ResourceAbsence WHERE Start = :startTime AND End = :endTime];
    }

    private static String appointmentSnapshot() {
        List<String> lines = new List<String>();
        for (ServiceAppointment appointment : [
            SELECT Id, Status, SchedStartTime, SchedEndTime, SystemModstamp FROM ServiceAppointment ORDER BY Id LIMIT 1000
        ]) {
            lines.add(JSON.serialize(appointment));
        }
        for (AssignedResource assignment : [
            SELECT Id, ServiceAppointmentId, ServiceResourceId, SystemModstamp FROM AssignedResource ORDER BY Id LIMIT 1000
        ]) {
            lines.add(JSON.serialize(assignment));
        }
        return String.join(lines, '|');
    }
}
