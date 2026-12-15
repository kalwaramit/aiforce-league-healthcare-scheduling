/**
 * Tests for GenerateReschedulingPlan. Slots come from StubSlotProvider, so no
 * test depends on the live Scheduler. All data is synthetic (ZZTEST, July 2031).
 * Every plan run goes through plan(), which also proves that no appointment,
 * assignment or absence was modified.
 */
@IsTest
private class GenerateReschedulingPlanTest {

    private static Integer lastQueries;

    @TestSetup
    static void setup() {
        TestDataFactory.createWorld();
    }

    // ─── Rules ───────────────────────────────────────────────────────────

    @IsTest
    static void shouldPickEarliestSlotWithSameDoctor_WhenPreferredProviderIsAbsentDoctor() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('SameDoctor',
            new Map<String, Object>{ 'Preferred_Provider__pc' => world.alphaId }, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider()
            .add(world.betaId, world.territoryId, at(15, 16, 0), 30)
            .add(world.alphaId, world.territoryId, at(15, 20, 0), 30)
            .add(world.alphaId, world.territoryId, at(16, 16, 0), 30);

        GenerateReschedulingPlan.Response response = plan(stub, TestDataFactory.ALPHA)[0];

        GenerateReschedulingPlan.Recommendation item = only(response);
        Assert.areEqual('SAME_DOCTOR', item.ruleApplied, 'Preferred provider is the absent doctor');
        Assert.areEqual('RECOMMENDED', item.status, 'A slot exists');
        Assert.areEqual(world.alphaId, item.recommendedDoctorId, 'Same doctor');
        Assert.areEqual(at(15, 20, 0), item.recommendedStart, 'Earliest Alpha slot, not Beta\'s earlier one');
        Assert.areEqual(at(15, 20, 30), item.recommendedEnd, 'Work type is 30 minutes');
        Assert.areEqual(TestDataFactory.ALPHA, response.doctorName, 'Doctor name echoed');
        Assert.areEqual(1, response.affectedCount, 'One affected appointment');
    }

    @IsTest
    static void shouldPickEarliestMorningSlotWithAnyDoctor_WhenMorningPreferred() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Morning',
            new Map<String, Object>{ 'Preferred_Time_of_Day__pc' => 'Morning' }, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider()
            .add(world.betaId, world.territoryId, at(15, 20, 0), 30)
            .add(world.gammaId, world.territoryId, at(16, 16, 0), 30)
            .add(world.betaId, world.territoryId, at(17, 16, 0), 30);

        GenerateReschedulingPlan.Recommendation item = only(plan(stub, TestDataFactory.ALPHA)[0]);

        Assert.areEqual('MORNING', item.ruleApplied, 'Morning rule');
        Assert.areEqual(world.gammaId, item.recommendedDoctorId, 'Earliest morning slot is Gamma\'s');
        Assert.areEqual(at(16, 16, 0), item.recommendedStart, 'Beta\'s earlier slot is in the afternoon');
        Assert.areEqual(TestDataFactory.GAMMA, item.recommendedDoctorName, 'Doctor name returned');
    }

    @IsTest
    static void shouldPickEarliestSlotWithAnyDoctor_WhenEarliestAvailable() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Earliest', new Map<String, Object>{
            'Preferred_Time_of_Day__pc' => 'No Preference',
            'Preferred_Provider_Gender__pc' => 'No Preference',
            'Preferred_Provider__pc' => world.betaId
        }, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider()
            .add(world.gammaId, world.territoryId, at(15, 20, 0), 30)
            .add(world.alphaId, world.territoryId, at(15, 21, 0), 30);

        GenerateReschedulingPlan.Recommendation item = only(plan(stub, TestDataFactory.ALPHA)[0]);

        Assert.areEqual('EARLIEST_AVAILABLE', item.ruleApplied, 'Earliest-available rule');
        Assert.areEqual(world.gammaId, item.recommendedDoctorId, 'Earliest slot wins regardless of doctor');
        Assert.areEqual(at(15, 20, 0), item.recommendedStart, 'Earliest slot');
    }

    @IsTest
    static void shouldPickEarliestSlotWithSameDoctor_WhenNoPreference() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('NoPref', null, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider()
            .add(world.betaId, world.territoryId, at(15, 16, 0), 30)
            .add(world.alphaId, world.territoryId, at(16, 16, 0), 30);

        GenerateReschedulingPlan.Recommendation item = only(plan(stub, TestDataFactory.ALPHA)[0]);

        Assert.areEqual('NO_PREFERENCE', item.ruleApplied, 'No-preference rule');
        Assert.areEqual(world.alphaId, item.recommendedDoctorId, 'Stays with the same doctor');
        Assert.areEqual(at(16, 16, 0), item.recommendedStart, 'Earliest Alpha slot, not Beta\'s earlier one');
    }

    // ─── Manual review ───────────────────────────────────────────────────

    @IsTest
    static void shouldFlagManualReview_WhenNoSlotMatchesPreferredDays() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Days',
            new Map<String, Object>{ 'Preferred_Days__pc' => 'Monday' }, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider()
            .add(world.alphaId, world.territoryId, at(15, 16, 0), 30)
            .add(world.alphaId, world.territoryId, at(16, 16, 0), 30);

        GenerateReschedulingPlan.Recommendation item = only(plan(stub, TestDataFactory.ALPHA)[0]);

        Assert.areEqual('MANUAL_REVIEW', item.status, 'Tuesday and Wednesday slots are excluded');
        Assert.areEqual('NO_SLOT_FOUND', item.reasonCode, 'Reason code');
        Assert.isNull(item.recommendedStart, 'No time recommended');
        Assert.isNull(item.recommendedDoctorId, 'No doctor recommended');
    }

    @IsTest
    static void shouldFlagManualReview_WhenSchedulerReturnsNoSlots() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Empty', null, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');

        GenerateReschedulingPlan.Recommendation item = only(plan(new StubSlotProvider(), TestDataFactory.ALPHA)[0]);

        Assert.areEqual('MANUAL_REVIEW', item.status, 'Nothing to recommend');
        Assert.areEqual('NO_SLOT_FOUND', item.reasonCode, 'Reason code');
    }

    @IsTest
    static void shouldFlagManualReview_WhenOnlySlotsInsideTheAbsence() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('During', null, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider().add(world.alphaId, world.territoryId, at(14, 22, 0), 30);

        GenerateReschedulingPlan.Recommendation item = only(plan(stub, TestDataFactory.ALPHA)[0]);

        Assert.areEqual('MANUAL_REVIEW', item.status, 'A slot during the absence is unusable');
        Assert.areEqual('NO_SLOT_FOUND', item.reasonCode, 'Reason code');
    }

    @IsTest
    static void shouldFlagManualReview_WhenSlotIsShorterThanTheWorkType() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Short', null, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider().add(world.alphaId, world.territoryId, at(15, 16, 0), 15);

        GenerateReschedulingPlan.Recommendation item = only(plan(stub, TestDataFactory.ALPHA)[0]);

        Assert.areEqual('NO_SLOT_FOUND', item.reasonCode, 'A 15-minute slot cannot hold a 30-minute visit');
    }

    @IsTest
    static void shouldFlagManualReview_WhenSlotServiceFails() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Down', null, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider();
        stub.shouldThrow = true;

        GenerateReschedulingPlan.Response response = plan(stub, TestDataFactory.ALPHA)[0];

        Assert.isTrue(response.isSuccess, 'The plan itself still succeeds');
        Assert.areEqual('SLOT_SEARCH_UNAVAILABLE', only(response).reasonCode, 'Appointments are flagged, not lost');
    }

    @IsTest
    static void shouldFlagManualReview_WhenProviderGenderIsRequired() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Gender',
            new Map<String, Object>{ 'Preferred_Provider_Gender__pc' => 'Female' }, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider().add(world.alphaId, world.territoryId, at(15, 16, 0), 30);

        GenerateReschedulingPlan.Recommendation item = only(plan(stub, TestDataFactory.ALPHA)[0]);

        Assert.areEqual('GENDER_RESTRICTION_UNVERIFIABLE', item.reasonCode, 'No doctor gender data exists');
        Assert.areEqual('MANUAL_REVIEW', item.status, 'Never guess a restriction');
    }

    @IsTest
    static void shouldUseDefaultProviderAndFlag_WhenNoStubAndNoCalloutAllowed() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Callout', null, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');

        GenerateReschedulingPlan.Response response = plan(null, TestDataFactory.ALPHA)[0];

        Assert.areEqual('SLOT_SEARCH_UNAVAILABLE', only(response).reasonCode,
            'The real provider cannot call out in a test, so the appointment is flagged');
    }

    // ─── Eligibility ─────────────────────────────────────────────────────

    @IsTest
    static void shouldSkipDoctorWithoutRequiredSkill() {
        TestDataFactory.World world = world();
        List<Skill> skills = [SELECT Id FROM Skill LIMIT 1];
        Assert.isFalse(skills.isEmpty(), 'The org needs at least one Skill (Apex cannot create them)');
        Skill skill = skills[0];
        insert new SkillRequirement(RelatedRecordId = world.workTypeId, SkillId = skill.Id);
        insert new ServiceResourceSkill(
            ServiceResourceId = world.gammaId, SkillId = skill.Id, EffectiveStartDate = Datetime.now().addDays(-1)
        );
        Account patient = TestDataFactory.createPatient('Skill', new Map<String, Object>{
            'Preferred_Time_of_Day__pc' => 'No Preference'
        }, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider()
            .add(world.betaId, world.territoryId, at(15, 16, 0), 30)
            .add(world.gammaId, world.territoryId, at(15, 20, 0), 30);

        GenerateReschedulingPlan.Recommendation item = only(plan(stub, TestDataFactory.ALPHA)[0]);

        Assert.areEqual(world.gammaId, item.recommendedDoctorId, 'Only Gamma holds the required skill');
    }

    @IsTest
    static void shouldSkipInactiveDoctor() {
        TestDataFactory.World world = world();
        update new ServiceResource(Id = world.betaId, IsActive = false);
        Account patient = TestDataFactory.createPatient('Inactive', new Map<String, Object>{
            'Preferred_Time_of_Day__pc' => 'No Preference'
        }, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider()
            .add(world.betaId, world.territoryId, at(15, 16, 0), 30)
            .add(world.gammaId, world.territoryId, at(15, 20, 0), 30);

        GenerateReschedulingPlan.Recommendation item = only(plan(stub, TestDataFactory.ALPHA)[0]);

        Assert.areEqual(world.gammaId, item.recommendedDoctorId, 'Inactive Beta is never offered');
    }

    // ─── Conflicts ───────────────────────────────────────────────────────

    @IsTest
    static void shouldNotDoubleBookADoctor_WhenTwoPatientsWantTheSameSlot() {
        TestDataFactory.World world = world();
        Account first = TestDataFactory.createPatient('First', null, true);
        Account second = TestDataFactory.createPatient('Second', null, true);
        TestDataFactory.createAppointment(first.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        TestDataFactory.createAppointment(second.Id, world.alphaId, at(14, 18, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider()
            .add(world.alphaId, world.territoryId, at(15, 16, 0), 30)
            .add(world.alphaId, world.territoryId, at(15, 16, 15), 30)
            .add(world.alphaId, world.territoryId, at(15, 16, 30), 30);

        GenerateReschedulingPlan.Response response = plan(stub, TestDataFactory.ALPHA)[0];

        Assert.areEqual(2, response.recommendations.size(), 'Both patients are planned');
        Assert.areEqual(at(15, 16, 0), byPatient(response, first.Id).recommendedStart, 'Earlier appointment gets the earliest slot');
        Assert.areEqual(at(15, 16, 30), byPatient(response, second.Id).recommendedStart,
            'The 16:15 slot overlaps the first booking, so the next free slot is used');
    }

    @IsTest
    static void shouldNotOverlapAPatientsOwnAppointments() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Twice', new Map<String, Object>{
            'Preferred_Time_of_Day__pc' => 'No Preference'
        }, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 19, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider()
            .add(world.alphaId, world.territoryId, at(15, 16, 0), 30)
            .add(world.betaId, world.territoryId, at(15, 16, 0), 30)
            .add(world.gammaId, world.territoryId, at(15, 17, 0), 30);

        GenerateReschedulingPlan.Response response = plan(stub, TestDataFactory.ALPHA)[0];

        List<GenerateReschedulingPlan.Recommendation> items = response.recommendations;
        Assert.areEqual(2, items.size(), 'Both appointments are planned');
        Assert.areEqual(at(15, 16, 0), items[0].recommendedStart, 'First takes 16:00');
        Assert.areEqual(at(15, 17, 0), items[1].recommendedStart,
            'The same patient cannot be in two places at 16:00, so the second takes 17:00');
    }

    // ─── Inputs ──────────────────────────────────────────────────────────

    @IsTest
    static void shouldReturnInvalidInput_WhenNameBlankOrDateMissing() {
        List<GenerateReschedulingPlan.Response> responses = plan(new StubSlotProvider(), new List<GenerateReschedulingPlan.Request>{
            request('   ', TestDataFactory.ABSENCE_DATE),
            request(null, TestDataFactory.ABSENCE_DATE),
            request(TestDataFactory.ALPHA, null)
        });

        for (GenerateReschedulingPlan.Response response : responses) {
            Assert.isFalse(response.isSuccess, 'Invalid input fails');
            Assert.areEqual('INVALID_INPUT', response.errorType, 'Error type');
            Assert.areEqual(0, response.affectedCount, 'Nothing affected');
        }
    }

    @IsTest
    static void shouldReturnDoctorNotFound_WhenNameMatchesNobody() {
        GenerateReschedulingPlan.Response response = plan(new StubSlotProvider(), 'ZZTEST Dr Nobody')[0];

        Assert.areEqual('DOCTOR_NOT_FOUND', response.errorType, 'Unknown doctor');
    }

    @IsTest
    static void shouldRejectAmbiguousName_WhenTwoActiveDoctorsShareIt() {
        TestDataFactory.createResource(TestDataFactory.ALPHA);

        GenerateReschedulingPlan.Response response = plan(new StubSlotProvider(), TestDataFactory.ALPHA)[0];

        Assert.isFalse(response.isSuccess, 'An ambiguous name is rejected');
        Assert.areEqual('AMBIGUOUS_DOCTOR', response.errorType, 'Never picks the first match');
        Assert.isNull(response.doctorId, 'No doctor chosen');
    }

    @IsTest
    static void shouldReturnNoAbsenceFound_WhenDoctorIsNotAbsentThatDay() {
        GenerateReschedulingPlan.Response response = plan(new StubSlotProvider(), new List<GenerateReschedulingPlan.Request>{
            request(TestDataFactory.ALPHA, TestDataFactory.ABSENCE_DATE.addDays(6))
        })[0];

        Assert.areEqual('NO_ABSENCE_FOUND', response.errorType, 'No absence on that date');
    }

    @IsTest
    static void shouldReturnEmptyPlan_WhenAbsentDoctorHasNoAppointments() {
        GenerateReschedulingPlan.Response response = plan(new StubSlotProvider(), TestDataFactory.ALPHA)[0];

        Assert.isTrue(response.isSuccess, 'An empty day is a valid plan');
        Assert.areEqual(0, response.affectedCount, 'Nothing affected');
        Assert.isTrue(response.recommendations.isEmpty(), 'No recommendations');
    }

    @IsTest
    static void shouldIgnoreCanceledAndCompletedAppointments() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Closed', null, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Canceled');
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 18, 0), world, 'Completed');
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 19, 0), world, 'Scheduled');

        GenerateReschedulingPlan.Response response = plan(new StubSlotProvider(), TestDataFactory.ALPHA)[0];

        Assert.areEqual(1, response.affectedCount, 'Only the active appointment is affected');
    }

    @IsTest
    static void shouldIgnoreAppointmentsOutsideTheAbsenceWindow() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Outside', null, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 14, 0), world, 'Scheduled');

        GenerateReschedulingPlan.Response response = plan(new StubSlotProvider(), TestDataFactory.ALPHA)[0];

        Assert.areEqual(0, response.affectedCount, 'An appointment before the absence starts is unaffected');
    }

    @IsTest
    static void shouldReturnEmptyList_WhenNoRequests() {
        Assert.isTrue(GenerateReschedulingPlan.generate(null).isEmpty(), 'Null input');
        Assert.isTrue(GenerateReschedulingPlan.generate(new List<GenerateReschedulingPlan.Request>()).isEmpty(), 'Empty input');
    }

    // ─── Access ──────────────────────────────────────────────────────────

    @IsTest
    static void shouldOmitPatientsTheUserCannotSee() {
        TestDataFactory.World world = world();
        Account visible = TestDataFactory.createPatient('Visible', null, true);
        Account hidden = TestDataFactory.createPatient('Hidden', null, true);
        ServiceAppointment visibleAppointment =
            TestDataFactory.createAppointment(visible.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        TestDataFactory.createAppointment(hidden.Id, world.alphaId, at(14, 18, 0), world, 'Scheduled');
        User reader = createReader(true);
        shareWith(reader, visible.Id, visibleAppointment.Id);
        StubSlotProvider stub = new StubSlotProvider().add(world.alphaId, world.territoryId, at(15, 16, 0), 30);

        GenerateReschedulingPlan.Response response;
        System.runAs(reader) {
            response = plan(stub, TestDataFactory.ALPHA)[0];
        }

        Assert.isTrue(response.isSuccess, 'The plan succeeds for what the user can see');
        Assert.areEqual(1, response.affectedCount, 'Only the visible patient is counted');
        Assert.areEqual(visible.Id, response.recommendations[0].patientAccountId, 'The visible patient is planned');
        for (GenerateReschedulingPlan.Recommendation item : response.recommendations) {
            Assert.areNotEqual(hidden.Id, item.patientAccountId, 'The hidden patient never appears');
            Assert.isFalse(String.valueOf(item.patientName).contains('Hidden'), 'The hidden patient\'s name never appears');
        }
    }

    @IsTest
    static void shouldReturnUnauthorized_WhenUserLacksFieldAccessToPreferences() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('NoFieldAccess', null, true);
        ServiceAppointment appointment =
            TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        User blocked = createReader(false);
        shareWith(blocked, patient.Id, appointment.Id);
        GenerateReschedulingPlan.Response response;

        System.runAs(blocked) {
            response = plan(new StubSlotProvider(), TestDataFactory.ALPHA)[0];
        }

        Assert.isFalse(response.isSuccess, 'Field-level security is enforced, so no plan is produced');
        Assert.areEqual('UNAUTHORIZED', response.errorType, 'Reported as unauthorized, not thrown');
    }

    // ─── Bulk ────────────────────────────────────────────────────────────

    @IsTest
    static void shouldPlanManyAppointmentsWithoutDoubleBooking() {
        TestDataFactory.World world = world();
        Integer total = 251;
        Integer slotCount = 40;
        List<Account> patients = new List<Account>();
        for (Integer i = 0; i < total; i++) {
            patients.add(TestDataFactory.createPatient('Bulk' + i, null, false));
        }
        insert patients;
        List<Id> accountIds = new List<Id>();
        List<Datetime> starts = new List<Datetime>();
        for (Integer i = 0; i < total; i++) {
            accountIds.add(patients[i].Id);
            starts.add(at(14, 15, 0).addMinutes(i));
        }
        TestDataFactory.createAppointments(accountIds, world.alphaId, starts, world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider();
        for (Integer i = 0; i < slotCount; i++) {
            stub.add(world.alphaId, world.territoryId, at(15, 16, 0).addMinutes(30 * i), 30);
        }

        GenerateReschedulingPlan.Response response = plan(stub, TestDataFactory.ALPHA)[0];
        Integer queriesUsed = lastQueries;

        Assert.areEqual(total, response.affectedCount, 'All appointments are affected');
        Assert.areEqual(total, response.recommendations.size(), 'Every appointment gets an outcome');
        Set<Datetime> usedStarts = new Set<Datetime>();
        Integer recommended = 0;
        for (GenerateReschedulingPlan.Recommendation item : response.recommendations) {
            if (item.status == 'RECOMMENDED') {
                recommended++;
                Assert.isTrue(usedStarts.add(item.recommendedStart), 'No slot is used twice');
            } else {
                Assert.areEqual('NO_SLOT_FOUND', item.reasonCode, 'Overflow is flagged');
            }
        }
        Assert.areEqual(slotCount, recommended, 'Exactly the available slots are used');
        Assert.areEqual(3, stub.callCount, 'One slot search per doctor, not per appointment');
        Assert.isTrue(queriesUsed <= 12, 'Query count is independent of the appointment count: ' + queriesUsed);
    }

    @IsTest
    static void shouldAnswerManyRequestsInOneCall() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Many', null, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider().add(world.alphaId, world.territoryId, at(15, 16, 0), 30);
        List<GenerateReschedulingPlan.Request> requests = new List<GenerateReschedulingPlan.Request>();
        for (Integer i = 0; i < 201; i++) {
            requests.add(request(TestDataFactory.ALPHA, TestDataFactory.ABSENCE_DATE));
        }

        List<GenerateReschedulingPlan.Response> responses = plan(stub, requests);

        Assert.areEqual(201, responses.size(), 'One response per request');
        for (GenerateReschedulingPlan.Response response : responses) {
            Assert.isTrue(response.isSuccess, 'Each request succeeds');
            Assert.areEqual(1, response.affectedCount, 'Each sees the same appointment');
        }
        Assert.areEqual(3, stub.callCount, 'Slot searches are cached across requests');
    }

    // ─── Read-only guarantee ─────────────────────────────────────────────

    @IsTest
    static void shouldPerformNoDml() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('ReadOnly', null, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider().add(world.alphaId, world.territoryId, at(15, 16, 0), 30);

        Test.startTest();
        GenerateReschedulingPlan.slotProvider = stub;
        GenerateReschedulingPlan.generate(new List<GenerateReschedulingPlan.Request>{
            request(TestDataFactory.ALPHA, TestDataFactory.ABSENCE_DATE)
        });
        Integer dmlStatements = Limits.getDmlStatements();
        Integer dmlRows = Limits.getDmlRows();
        Test.stopTest();

        Assert.areEqual(0, dmlStatements, 'The action issues no DML');
        Assert.areEqual(0, dmlRows, 'The action touches no rows');
    }

    @IsTest
    static void shouldGiveTheSamePlanTwice() {
        TestDataFactory.World world = world();
        Account patient = TestDataFactory.createPatient('Repeat', null, true);
        TestDataFactory.createAppointment(patient.Id, world.alphaId, at(14, 17, 0), world, 'Scheduled');
        StubSlotProvider stub = new StubSlotProvider().add(world.alphaId, world.territoryId, at(15, 16, 0), 30);
        List<GenerateReschedulingPlan.Request> requests = new List<GenerateReschedulingPlan.Request>{
            request(TestDataFactory.ALPHA, TestDataFactory.ABSENCE_DATE)
        };

        Test.startTest();
        GenerateReschedulingPlan.slotProvider = stub;
        GenerateReschedulingPlan.Recommendation first = only(GenerateReschedulingPlan.generate(requests)[0]);
        GenerateReschedulingPlan.Recommendation second = only(GenerateReschedulingPlan.generate(requests)[0]);
        Test.stopTest();

        Assert.areEqual(first.recommendedStart, second.recommendedStart, 'Same input, same plan');
        Assert.areEqual(first.recommendedDoctorId, second.recommendedDoctorId, 'Same input, same doctor');
    }

    // ─── Planner and provider units ──────────────────────────────────────

    @IsTest
    static void shouldClassifyPreferences() {
        Id absent = world().alphaId;
        ReschedulingModels.Preferences prefs = new ReschedulingModels.Preferences();
        Assert.areEqual(ReschedulingModels.Rule.NO_PREFERENCE, ReschedulingPlanner.classify(prefs, absent), 'Empty');
        Assert.areEqual(ReschedulingModels.Rule.NO_PREFERENCE, ReschedulingPlanner.classify(null, absent), 'Null');
        prefs.timeOfDay = 'Morning';
        Assert.areEqual(ReschedulingModels.Rule.MORNING, ReschedulingPlanner.classify(prefs, absent), 'Morning');
        prefs.providerId = absent;
        Assert.areEqual(ReschedulingModels.Rule.SAME_DOCTOR, ReschedulingPlanner.classify(prefs, absent), 'Provider wins over time');
        prefs = new ReschedulingModels.Preferences();
        prefs.gender = 'No Preference';
        Assert.areEqual(ReschedulingModels.Rule.EARLIEST_AVAILABLE, ReschedulingPlanner.classify(prefs, absent), 'Explicit no preference');
    }

    @IsTest
    static void shouldSummarizePreferences() {
        ReschedulingModels.Preferences prefs = new ReschedulingModels.Preferences();
        Assert.areEqual('No preferences recorded', ReschedulingPlanner.summarize(prefs), 'Empty');
        prefs.days = new Set<String>{ 'Monday' };
        prefs.timeOfDay = 'Morning';
        Assert.areEqual('Days: Monday; Time of day: Morning', ReschedulingPlanner.summarize(prefs), 'Days and time');
    }

    @IsTest
    static void shouldParseSchedulerResponse() {
        Test.setMock(HttpCalloutMock.class, new SchedulerMock(200,
            '{"timeSlots":[{"startTime":"2031-07-15T16:00:00.000+0000","endTime":"2031-07-15T16:30:00.000+0000",'
            + '"territoryId":"' + world().territoryId + '"}]}'));
        ReschedulingModels.SlotSearch search = new ReschedulingModels.SlotSearch();
        search.workTypeId = world().workTypeId;
        search.territoryId = world().territoryId;
        search.doctorId = world().alphaId;
        search.windowStart = at(15, 0, 0);
        search.windowEnd = at(30, 0, 0);

        Test.startTest();
        List<ReschedulingModels.Slot> slots = new SchedulerRestSlotProvider(null).findSlots(search);
        Test.stopTest();

        Assert.areEqual(1, slots.size(), 'One slot parsed');
        Assert.areEqual(at(15, 16, 0), slots[0].startTime, 'Start parsed as UTC');
        Assert.areEqual(at(15, 16, 30), slots[0].endTime, 'End parsed as UTC');
        Assert.areEqual(world().alphaId, slots[0].doctorId, 'Slot is attributed to the searched doctor');
    }

    @IsTest
    static void shouldThrow_WhenSchedulerReturnsAnError() {
        Test.setMock(HttpCalloutMock.class, new SchedulerMock(500, '{}'));
        ReschedulingModels.SlotSearch search = new ReschedulingModels.SlotSearch();
        search.workTypeId = world().workTypeId;
        search.territoryId = world().territoryId;
        search.doctorId = world().alphaId;
        search.windowStart = at(15, 0, 0);
        search.windowEnd = at(30, 0, 0);

        Test.startTest();
        try {
            new SchedulerRestSlotProvider(world().alphaId).findSlots(search);
            Assert.fail('Expected SchedulerRestException');
        } catch (SchedulerRestSlotProvider.SchedulerRestException e) {
            Assert.isTrue(e.getMessage().contains('500'), 'Message carries the status code');
        }
        Test.stopTest();
    }

    // ─── Helpers ─────────────────────────────────────────────────────────

    private class SchedulerMock implements HttpCalloutMock {
        private final Integer status;
        private final String body;
        SchedulerMock(Integer status, String body) {
            this.status = status;
            this.body = body;
        }
        public HttpResponse respond(HttpRequest request) {
            HttpResponse response = new HttpResponse();
            response.setStatusCode(status);
            response.setBody(body);
            return response;
        }
    }

    private static TestDataFactory.World world() {
        TestDataFactory.World world = new TestDataFactory.World();
        world.territoryId = [SELECT Id FROM ServiceTerritory WHERE Name = 'ZZTEST Territory'].Id;
        world.workTypeId = [SELECT Id FROM WorkType WHERE Name = 'ZZTEST Follow-up'].Id;
        world.alphaId = [SELECT Id FROM ServiceResource WHERE Name = :TestDataFactory.ALPHA].Id;
        world.betaId = [SELECT Id FROM ServiceResource WHERE Name = :TestDataFactory.BETA].Id;
        world.gammaId = [SELECT Id FROM ServiceResource WHERE Name = :TestDataFactory.GAMMA].Id;
        return world;
    }

    private static Datetime at(Integer day, Integer hour, Integer minute) {
        return Datetime.newInstanceGmt(2031, 7, day, hour, minute, 0);
    }

    private static GenerateReschedulingPlan.Request request(String name, Date day) {
        GenerateReschedulingPlan.Request request = new GenerateReschedulingPlan.Request();
        request.doctorName = name;
        request.appointmentDate = day;
        return request;
    }

    private static List<GenerateReschedulingPlan.Response> plan(StubSlotProvider stub, String doctorName) {
        return plan(stub, new List<GenerateReschedulingPlan.Request>{ request(doctorName, TestDataFactory.ABSENCE_DATE) });
    }

    /**
     * Runs the action and proves it changed nothing: appointments, assignments and absences
     * are snapshotted before and compared after.
     */
    private static List<GenerateReschedulingPlan.Response> plan(
        StubSlotProvider stub, List<GenerateReschedulingPlan.Request> requests
    ) {
        String before = snapshot();
        GenerateReschedulingPlan.slotProvider = stub;
        Test.startTest();
        List<GenerateReschedulingPlan.Response> responses = GenerateReschedulingPlan.generate(requests);
        lastQueries = Limits.getQueries();
        Test.stopTest();
        Assert.areEqual(before, snapshot(), 'No appointment, assignment or absence was modified');
        return responses;
    }

    private static String snapshot() {
        List<String> lines = new List<String>();
        for (ServiceAppointment appointment : [
            SELECT Id, Status, SchedStartTime, SchedEndTime, ServiceTerritoryId, SystemModstamp
            FROM ServiceAppointment
            ORDER BY Id LIMIT 10000
        ]) {
            lines.add(JSON.serialize(appointment));
        }
        for (AssignedResource assignment : [
            SELECT Id, ServiceAppointmentId, ServiceResourceId, SystemModstamp FROM AssignedResource ORDER BY Id LIMIT 10000
        ]) {
            lines.add(JSON.serialize(assignment));
        }
        for (ResourceAbsence absence : [
            SELECT Id, ResourceId, Start, End, Type, SystemModstamp FROM ResourceAbsence ORDER BY Id LIMIT 10000
        ]) {
            lines.add(JSON.serialize(absence));
        }
        return String.join(lines, '|');
    }

    private static GenerateReschedulingPlan.Recommendation only(GenerateReschedulingPlan.Response response) {
        Assert.isTrue(response.isSuccess, 'The plan should succeed: ' + response.errorMessage);
        Assert.areEqual(1, response.recommendations.size(), 'Exactly one recommendation expected');
        return response.recommendations[0];
    }

    private static GenerateReschedulingPlan.Recommendation byPatient(
        GenerateReschedulingPlan.Response response, Id accountId
    ) {
        for (GenerateReschedulingPlan.Recommendation item : response.recommendations) {
            if (item.patientAccountId == accountId) {
                return item;
            }
        }
        Assert.fail('No recommendation for the patient');
        return null;
    }

    /** A Standard User who can read the scheduling objects (or none of them). */
    private static User createReader(Boolean withAccess) {
        User reader = TestDataFactory.createUsers(1)[0];
        if (!withAccess) {
            return reader;
        }
        System.runAs(new User(Id = UserInfo.getUserId())) {
            PermissionSet permissionSet = new PermissionSet(Name = 'ZZTEST_Reader' + reader.Alias, Label = 'ZZTEST Reader');
            insert permissionSet;
            List<ObjectPermissions> objectPermissions = new List<ObjectPermissions>();
            for (String objectName : new List<String>{
                'ServiceResource', 'ServiceTerritory', 'OperatingHours', 'ResourceAbsence',
                'AssignedResource', 'ServiceAppointment', 'WorkType', 'SkillRequirement', 'ServiceResourceSkill',
                'AppointmentSchedulingPolicy', 'Account'
            }) {
                objectPermissions.add(new ObjectPermissions(
                    ParentId = permissionSet.Id, SobjectType = objectName, PermissionsRead = true
                ));
            }
            Database.insert(objectPermissions, false);
            List<FieldPermissions> fieldPermissions = new List<FieldPermissions>();
            for (String fieldName : new List<String>{
                'Preferred_Provider__pc', 'Preferred_Days__pc', 'Preferred_Time_of_Day__pc',
                'Preferred_Provider_Gender__pc', 'Preferred_Contact_Method__pc'
            }) {
                // Person-account fields (__pc) are stored as Contact fields (__c).
                fieldPermissions.add(new FieldPermissions(
                    ParentId = permissionSet.Id, SobjectType = 'Contact',
                    Field = 'Contact.' + fieldName.replace('__pc', '__c'), PermissionsRead = true
                ));
                fieldPermissions.add(new FieldPermissions(
                    ParentId = permissionSet.Id, SobjectType = 'Account', Field = 'Account.' + fieldName, PermissionsRead = true
                ));
            }
            Database.insert(fieldPermissions, false);
            insert new PermissionSetAssignment(AssigneeId = reader.Id, PermissionSetId = permissionSet.Id);
        }
        return reader;
    }

    private static void shareWith(User reader, Id accountId, Id appointmentId) {
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert new AccountShare(
                AccountId = accountId, UserOrGroupId = reader.Id, AccountAccessLevel = 'Read',
                OpportunityAccessLevel = 'None', CaseAccessLevel = 'None', RowCause = 'Manual'
            );
            insert new ServiceAppointmentShare(
                ParentId = appointmentId, UserOrGroupId = reader.Id, AccessLevel = 'Read', RowCause = 'Manual'
            );
        }
    }
}
