/**
 * Source of bookable appointment slots. The production implementation calls
 * the Salesforce Scheduler; tests supply a stub.
 */
public interface ISchedulingSlotProvider {
    /**
     * @param search Work type, doctor, territory and time window to search
     * @return Bookable slots, possibly empty. Implementations throw on failure.
     */
    List<ReschedulingModels.Slot> findSlots(ReschedulingModels.SlotSearch search);
}
