namespace Origo.Bifrost.Dimensions.Test;

using Microsoft.Finance.Dimension;
using Microsoft.Finance.GeneralLedger.Ledger;
using Microsoft.Utilities;
using Origo.Bifrost;
using Origo.Bifrost.Dimensions;
using System.TestLibraries.Security.AccessControl;
using System.TestLibraries.Utilities;

/// <summary>
/// A caller for issue #53 who may read the general ledger and use Bifrost, but holds no Bifrost Dimensions set. Every shipped
/// set with ledger rights either grants execute on all codeunits or includes the Dimensions sets, so none of them can be that
/// caller. It is used by the tests only and is never a product role.
/// </summary>
permissionset 98302 "Dim Refusal Test ori"
{
    Access = Internal;
    Assignable = false;
    Caption = 'Dimensions refusal tests', Locked = true;
    IncludedPermissionSets = "BIFROST Read ori";
    ExcludedPermissionSets = "BIFROST DIMRead ori";
    Permissions =
        tabledata "G/L Entry" = R,
        tabledata Dimension = R,
        tabledata "Dimension Set Entry" = R,
        // Foundation opens this buffer after the first answered call of a day, to schedule its daily usage sync. BIFROST Read
        // grants the codeunit of that step but not the table, so without it the permitted call fails when the day is still due.
        table "Name/Value Buffer" = X,
        // No shipped Dimensions set grants this codeunit. It is granted here so that only the handler is missing.
        codeunit "Dim Request Check ori" = X,
        codeunit "Dim Refusal Tst ori" = X,
        codeunit "Library Assert" = X,
        codeunit "Library - Lower Permissions" = X,
        codeunit "Permissions Mock" = X;
}
