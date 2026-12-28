namespace Origo.Bifrost.Dimensions;

/// <summary>
/// Grants execute on the Bifrost Dimensions registration, registry, find and request check codeunits. It grants no table of the base
/// application: the posted ledgers, posted documents and dimension sets are read through the scoped Permissions of the
/// reader codeunits, so a user reads them only with their own base-application read role (AppSource AS0112).
/// </summary>
permissionset 10076486 "BIFROST DIM ori"
{
    Assignable = true;
    Access = Public;
    Caption = 'Bifrost Dimensions', MaxLength = 30, Comment = 'is-IS=Bifröst - víddir';
    Permissions =
        codeunit "Dimensions Registration ori" = X,
        codeunit "Dim Target Registry ori" = X,
        codeunit "Dimensions Find Impl ori" = X,
        codeunit "Dim Request Check ori" = X;
}
