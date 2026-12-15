# Salesforce setup and validation

Use a non-production Salesforce org with Health Cloud, Intelligent Appointment Management, Salesforce Scheduler and Person Accounts. Use Salesforce CLI with API version 68.0 support. The trial org's credentials, endpoint URLs and patient records are excluded.

## Org dependencies

1. Configure a service territory and its time zone, operating hours, work types, provider resources, territory memberships and skills. Set up native Scheduler and verify it returns an available slot for a synthetic provider and visit type.
2. Configure a same-org Named Credential named `Scheduler_Self` for the Scheduler REST endpoint used by `SchedulerRestSlotProvider`. Configure its credential principal for only the intended runtime users. Manage identity, tokens and secrets directly in Salesforce Setup.
3. Deploy or map the Contact fields in this project. The Apex selectors refer to the Person Account `__pc` fields. Existing orgs may already have the same fields.
4. Review the `Healthcare Scheduling Care Coordinator` permission set and add the object, field and record access appropriate to the target org. Assign it only to intended users. Confirm the test profiles, Person Account record type and sharing configuration used by the Apex tests exist in the target org.

## Validate and deploy

From the repository root, authenticate to your own test org and run a dry run before deployment.

```sh
sf org login web --alias healthcare-demo
sf project deploy start --dry-run --manifest manifest/package.xml --target-org healthcare-demo --test-level RunSpecifiedTests --tests RegisterDoctorAbsenceFlowTest --tests GenerateReschedulingPlanTest
```

Resolve any metadata or feature differences in the target org and review the dry-run result before performing the live deployment. Then use the same command without `--dry-run` and verify the deployed Flow version and permissions in Salesforce Setup. The Flow XML in this repository was reconstructed from the deployed metadata, so the dry run is also a check of the export. Separate native FlowTest metadata and a combined-run report were not recovered. The included Apex Flow-interview tests exercise the Flow through its inputs and outputs.

## Configure the optional MCP connection

In Salesforce Setup, open API Catalog and create the Salesforce-hosted server `HealthcareSchedulingMCP`. Add only the `RegisterDoctorAbsence` Flow and `GenerateReschedulingPlan` Apex action. Document inputs and boundaries and mark the Apex tool read-only. Restrict its client access to the care coordinator users, and verify permissions before activating. Register a supported assistant through Salesforce's client setup, using OAuth and the server URL generated for your org.

- [Salesforce custom MCP server setup](https://help.salesforce.com/s/articleView?id=platform.api_catalog_create_custom_salesforce_mcp_servers.htm&language=en_US&type=5)
- [Salesforce hosted MCP client setup](https://developer.salesforce.com/docs/platform/hosted-mcp-servers/guide/client-connection-overview.html)
