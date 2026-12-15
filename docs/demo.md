# Demo walkthrough

The trial org was used for a single manual approval-gated absence workflow. This walkthrough uses anonymized visit labels and excludes patient names and record IDs.

1. Find the active provider and verify the clinic's time zone.
2. Show the start and end of the proposed absence and wait for approval of that exact interval. The full-day demo used local midnight through the following midnight.
3. Run `RegisterDoctorAbsence`. Independently verify that Salesforce contains exactly one matching absence.
4. Run `GenerateReschedulingPlan`, then compare the affected visits with any recommendations. Keep the final decision with the care coordinator.

| Visit | Original local time | Review outcome |
|---|---|---|
| A | 8:00–8:45 a.m. | Same doctor on a later preferred weekday during the morning |
| B | 8:45–9:15 a.m. | Same doctor the next morning |
| C | 9:15–10:00 a.m. | Alternate specialist with the same medical specialty |
| D | 10:00–10:45 a.m. | Morning option for discussion after contacting the patient |
| E | 11:00–11:45 a.m. | Manual review because an alternate provider matching all requirements was not verified |

The Apex action identified all five appointments but returned manual review. Its slot integration returned no usable slots for four visits, and the fifth required verification of a provider constraint. The candidate options in the table were checked separately through native Salesforce Scheduler. No appointment was canceled, changed or booked during the absence workflow.

## Design trade-offs

- The Flow handles a small write with clear outcomes. Apex supports bulk lookups, preference rules and conflicts across proposals.
- The planner performs no writes. A separate booking workflow should recheck availability immediately before confirmation.
- The Flow reuses exact matches from earlier requests. The demo did not establish protection from simultaneous duplicate requests.
- End-to-end Gmail and Dot monitoring were not verified in the manual demonstration. The intended monitoring design treats notices as data and requires approval before an absence write.
