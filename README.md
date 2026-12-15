# AIforce League Challenge 1: Healthcare Scheduling

A Salesforce Health Cloud portfolio project that lets a care coordinator record an approved doctor absence and review rescheduling options while all existing appointments stay in place.

## Project at a glance

| Step | Salesforce capability | Why it matters |
|---|---|---|
| Discover and book | Health Cloud Intelligent Appointment Management and native Scheduler | Reuses the same availability and booking engine as the scheduling console |
| Register an absence | Autolaunched `RegisterDoctorAbsence` Flow in user context | Validates the request and returns an existing exact match on repeated requests |
| Build a plan | Read-only `GenerateReschedulingPlan` Invocable Apex action | Evaluates provider availability and patient preferences while keeping decision and booking separate |
| Expose the workflow | `HealthcareSchedulingMCP` with exactly two tools | Gives an assistant an explicitly limited interface |
| Review the result | Side-by-side comparison of original visits and candidate slots | Makes manual-review cases and optional next steps clear |

All six build tasks passed official League validation. The challenge dashboard reported 100/200 total points. The demo confirmed one full-day absence, five affected appointments and no changes to those appointments. The planning action returned manual-review rows, and a separate native Scheduler lookup verified the alternatives shown in the [demo walkthrough](docs/demo.md).

## Architecture

```mermaid
flowchart TD
    A["Care coordinator reviews absence"] --> B["RegisterDoctorAbsence Flow"]
    B --> C["ResourceAbsence record"]
    C --> D["GenerateReschedulingPlan Apex"]
    D --> E["Appointments and patient preferences"]
    D --> F["Scheduler availability"]
    D --> G["Read-only plan for review"]
```

A `ServiceResource` represents the doctor, and `ServiceTerritoryMember` links the doctor to a facility. `AssignedResource` connects the doctor to each `ServiceAppointment`. The Flow records an interval in `ResourceAbsence`. Apex compares appointment intervals against the absence, reads preferences from Person Account fields, and filters or ranks slots. It handles invalid inputs, permission limits, unavailable slots and scheduling conflicts.

The two assistant-callable actions have distinct effects. **RegisterDoctorAbsence** creates or reuses only an absence record. **GenerateReschedulingPlan** returns recommendations and manual-review reasons without writing any records.

## Repository contents

- `force-app/main/default/classes/` contains the invocable action, planner, selector, slot-provider interface and adapters, test factory and tests.
- `force-app/main/default/flows/` contains the absence Flow metadata reconstructed from the deployed version.
- `force-app/main/default/objects/Contact/fields/` contains scheduling preference metadata. Salesforce exposes Contact custom fields on Person Accounts with the `__pc` suffix.
- `force-app/main/default/permissionsets/` contains the Flow and Apex execution permission set.
- `manifest/package.xml` and `sfdx-project.json` define the Salesforce DX project.
- [Setup and validation](docs/setup.md) describes the org-specific prerequisites and deployment commands.
- [Demo walkthrough](docs/demo.md) explains the approval gate, live results and implementation trade-offs.

This repository contains source from the challenge org and reconstructed Metadata API XML for the Flow and field definitions. The XML was checked locally. A clean-org deployment of this repository has not been verified. See the setup guide for prerequisites and components that are configured in Salesforce Setup.
