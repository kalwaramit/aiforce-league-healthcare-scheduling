/**
 * Production slot provider. Calls the Salesforce Scheduler "Get Appointment Slots"
 * REST resource (POST /scheduling/getAppointmentSlots), which applies operating
 * hours, absences, existing bookings, work type duration and the scheduling policy.
 *
 * The call goes to this org through a Named Credential named Scheduler_Self that
 * authenticates as the running user. That credential is NOT part of this
 * deployment and must be created before the class can return slots; until
 * then findSlots throws and GenerateReschedulingPlan flags appointments for
 * manual review.
 */
public with sharing class SchedulerRestSlotProvider implements ISchedulingSlotProvider {

    @TestVisible
    private static final String ENDPOINT = 'callout:Scheduler_Self/services/data/v68.0/scheduling/getAppointmentSlots';
    private static final Integer TIMEOUT_MILLIS = 60000;
    private static final Integer HTTP_OK = 200;

    private final Id schedulingPolicyId;

    /**
     * @param schedulingPolicyId Scheduling policy to apply; may be null
     */
    public SchedulerRestSlotProvider(Id schedulingPolicyId) {
        this.schedulingPolicyId = schedulingPolicyId;
    }

    /**
     * @param search Work type, territory, doctor and time window
     * @return Bookable slots for the doctor
     * @throws SchedulerRestException when the service call fails
     */
    public List<ReschedulingModels.Slot> findSlots(ReschedulingModels.SlotSearch search) {
        HttpRequest request = new HttpRequest();
        request.setEndpoint(ENDPOINT);
        request.setMethod('POST');
        request.setTimeout(TIMEOUT_MILLIS);
        request.setHeader('Content-Type', 'application/json');
        request.setBody(buildBody(search));

        HttpResponse response = new Http().send(request);
        if (response.getStatusCode() != HTTP_OK) {
            throw new SchedulerRestException('Scheduler returned HTTP ' + response.getStatusCode());
        }
        return parse(response.getBody(), search);
    }

    @TestVisible
    private String buildBody(ReschedulingModels.SlotSearch search) {
        Map<String, Object> body = new Map<String, Object>{
            'startTime' => search.windowStart.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\''),
            'endTime' => search.windowEnd.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\''),
            'workType' => new Map<String, Object>{ 'id' => search.workTypeId },
            'territoryIds' => new List<Id>{ search.territoryId },
            'requiredResourceIds' => new List<Id>{ search.doctorId }
        };
        if (schedulingPolicyId != null) {
            body.put('schedulingPolicyId', schedulingPolicyId);
        }
        return JSON.serialize(body);
    }

    @TestVisible
    private List<ReschedulingModels.Slot> parse(String responseBody, ReschedulingModels.SlotSearch search) {
        List<ReschedulingModels.Slot> slots = new List<ReschedulingModels.Slot>();
        Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped(responseBody);
        List<Object> timeSlots = (List<Object>) parsed.get('timeSlots');
        if (timeSlots == null) {
            return slots;
        }
        for (Object item : timeSlots) {
            Map<String, Object> raw = (Map<String, Object>) item;
            ReschedulingModels.Slot slot = new ReschedulingModels.Slot();
            slot.doctorId = search.doctorId;
            slot.territoryId = (Id) raw.get('territoryId');
            slot.startTime = (Datetime) JSON.deserialize('"' + (String) raw.get('startTime') + '"', Datetime.class);
            slot.endTime = (Datetime) JSON.deserialize('"' + (String) raw.get('endTime') + '"', Datetime.class);
            slots.add(slot);
        }
        return slots;
    }

    /** Raised when the Scheduler call fails. */
    public class SchedulerRestException extends Exception {
    }
}
