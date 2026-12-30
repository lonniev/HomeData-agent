- CI now fetches the live "HomeData AppStore" and "HomeData Mac AppStore"
  profiles and fails when either one does not grant a restricted entitlement
  that `HomeData.entitlements` claims (`scripts/check_profile_entitlements.py`).
  A new capability that lands without a provision-capabilities rerun now fails
  the PR instead of shipping a Mac build that macOS refuses to open. The job
  prints what each profile grants, which makes a "profile is invalid" report
  quick to rule in or out.
