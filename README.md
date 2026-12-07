# Bifröst Dimensions

**App name:** Bifrost Dimensions
**Publisher:** Origo — **Version:** 28.0.0.0 — **Target:** Cloud (BC 28.0, runtime 17.0)
**App ID:** `a28df59b-665a-4e29-a84b-8fa4de15eec1` — **Test app ID:** `b5c614e9-7a4c-4a12-a568-57aeb3f9ee50`
**Object ID range:** 10076485–10076534 (tests 98300–98399) — **Namespace:** `Origo.Bifrost.Dimensions`

Bifrost Dimensions corrects dimensions on posted entries and documents through Bifröst message types. The message types
find posted entries and documents by their dimensions, preview a dimension correction with validation, run it with a
correction log, and undo it. It combines the two Business Central sources for this work: Origo Dimension Correction and
Microsoft Dimension Correction. **Message types only, no UI:** the app has no pages, and assistants and integrations
use the message types.

**Status:** first release 28.0.0 in preparation (tracker #16). Seven message types: `Dimensions.Entries.Find`,
`Dimensions.Correction.Preview`, `.Run`, `.Get` and `.Undo`, and `Dimensions.Setup.Get` / `.Set`. Requires Bifrost
Foundation 28.0.22.0 or later. The app reports its status (ready, no setup needed, next step) to `Help.Apps.Get`. Built under epic businesscentralal/bifrost-support#44.

Foundation discovers this app on **Bifrost Setup** through its application registry. Assign `BIFROST DIM ori`,
`BIFROST DIMFull ori` or `BIFROST DIMRead ori` alongside the appropriate Foundation role. The object allocation is
recorded in [.claude/CLAUDE.md](.claude/CLAUDE.md).

### Allowed posting periods

Preview and Run (including background runs) refuse rows whose posting date is outside the inclusive `Allow Posting From` / `Allow Posting To` range in General Ledger Setup. If either bound is set for the current user in User Setup, the user range replaces the company range. An empty bound is open; empty posting dates are unchanged. The refusal names the date, range and setup source. Undo returns `PreconditionFailed` and writes nothing if any logged row is outside the period. Open the period in General Ledger Setup or change the user range in User Setup before retrying, or correct only rows inside the period.
