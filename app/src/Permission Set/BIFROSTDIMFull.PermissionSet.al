namespace Origo.Bifrost.Dimensions;

/// <summary>
/// Full Bifrost Dimensions role. Includes the read role; grants Dimensions.Setup.Set (this app's setup and blocked list) Dimensions.Correction.Run and Dimensions.Correction.Undo (the correction log; the posted records through the writer codeunit's scoped permissions).
/// </summary>
permissionset 10076487 "BIFROST DIMFull ori"
{
    Assignable = true;
    Access = Public;
    Caption = 'Bifrost Dimensions Full', MaxLength = 30, Comment = 'is-IS=Bifröst - víddir (fullt)';
    IncludedPermissionSets = "BIFROST DIMRead ori";
    Permissions =
        tabledata "Dimension Corr. Setup ori" = RIMD,
        tabledata "Dim. Corr. Blocked Dim. ori" = RIMD,
        tabledata "Dimension Correction ori" = RIMD,
        tabledata "Dim. Correction Line ori" = RIMD,
        table "Dimension Correction ori" = X,
        table "Dim. Correction Line ori" = X,
        codeunit "Dim Setup Set Impl ori" = X,
        codeunit "Dim Corr Run Impl ori" = X,
        codeunit "Dim Corr Background ori" = X,
        codeunit "Dim Corr Task Failed ori" = X,
        codeunit "Dim Corr Undo Impl ori" = X,
        codeunit "Dim Corr. Writer ori" = X;
}
