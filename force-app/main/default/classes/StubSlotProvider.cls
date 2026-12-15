/**
 * Test double for ISchedulingSlotProvider. Returns canned slots, counts calls
 * and can be told to fail.
 */
@IsTest
public with sharing class StubSlotProvider implements ISchedulingSlotProvider {

    public Boolean shouldThrow = false;
    public Integer callCount = 0;
    private final List<ReschedulingModels.Slot> slots = new List<ReschedulingModels.Slot>();

    /**
     * @param doctorId Doctor who owns the slot
     * @param territoryId Territory of the slot
     * @param startTime Slot start
     * @param minutes Slot length in minutes
     * @return This stub, for chaining
     */
    public StubSlotProvider add(Id doctorId, Id territoryId, Datetime startTime, Integer minutes) {
        ReschedulingModels.Slot slot = new ReschedulingModels.Slot();
        slot.doctorId = doctorId;
        slot.territoryId = territoryId;
        slot.startTime = startTime;
        slot.endTime = startTime.addMinutes(minutes);
        slots.add(slot);
        return this;
    }

    public List<ReschedulingModels.Slot> findSlots(ReschedulingModels.SlotSearch search) {
        callCount++;
        if (shouldThrow) {
            throw new SchedulerRestSlotProvider.SchedulerRestException('Stubbed failure');
        }
        List<ReschedulingModels.Slot> result = new List<ReschedulingModels.Slot>();
        for (ReschedulingModels.Slot slot : slots) {
            if (slot.doctorId == search.doctorId && slot.territoryId == search.territoryId
                && slot.startTime >= search.windowStart && slot.startTime < search.windowEnd) {
                result.add(slot);
            }
        }
        return result;
    }
}
