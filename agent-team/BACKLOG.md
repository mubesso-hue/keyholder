# Keyholder backlog

The agents take the first item under Ready that has no open pull request. An
item leaves this file in the pull request that finishes it. Reorder, edit or
delete anything. To answer an item under Needs Marc, write the answer below it
and move it to Ready.

## Ready

### docs-match: make PLAN.md and README.md match the app
PLAN.md section 1 still says "No websites in v1", though website blocking is
built. README.md says the billing functions "have not yet run against a live
RevenueCat project", and also that a sandbox purchase was tested end to end.
Done when:
- Both are settled from the code and the README's status section.
- Any other mismatch found in PLAN.md sections 1 to 3 is fixed, or listed under
  Needs Marc if the code, not the document, looks wrong.
- Only PLAN.md, README.md and BACKLOG.md change.

### lock-paths-review: find ways a lock can open early or trap someone
The simulator can't prove Screen Time, so the rules need careful reading and
tests: ShieldController, MonitorExtension, GivenTime, UsageMarks, TrustedClock,
FocusSchedule, and the switch between keyholders (migrations 0028 and 0029).
Done when:
- Midnight, a changed clock, travel, an app killed mid-count, being offline, and
  a switch that expires during an emergency unlock have each been traced.
- Every problem found is fixed with a test that failed before, or listed under
  Needs Marc when it changes a product rule.
- Steps to confirm on two phones are in the pull request.

## Needs Marc
