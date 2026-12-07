namespace Origo.Bifrost.Dimensions;

using Origo.Bifrost;

/// <summary>
/// Answers the Foundation event Help.Apps.Get raises for each installed app (OnGetAppStatus) for Bifrost Dimensions.
/// The app needs no setup before its message types work: the per-company setup has defaults. It is therefore always ready,
/// has no setup steps, names the most useful read message type as the next step and says so in one note.
/// Read-only, no external calls, no table reads, no licence state.
/// </summary>
codeunit 10076527 "Dimensions App Status ori"
{
    Access = Internal;
    InherentPermissions = X;
    InherentEntitlements = X;

    var
        NoSetupNoteLbl: Label 'No setup is needed: defaults apply. Use Dimensions.Setup.Get and Dimensions.Setup.Set only to change the background threshold, the reason requirement or the blocked dimensions.', Comment = 'is-IS=Engin uppsetning er nauðsynleg: sjálfgefin gildi gilda. Notaðu Dimensions.Setup.Get og Dimensions.Setup.Set aðeins til að breyta mörkum bakgrunnsvinnslu, kröfu um ástæðu eða læstum víddum.';
        FindNextLbl: Label 'Use Dimensions.Entries.Find to find posted entries and documents by their dimensions.', Comment = 'is-IS=Notaðu Dimensions.Entries.Find til að finna bókaðar færslur og skjöl eftir víddum.';
        FindTypeTok: Label 'Dimensions.Entries.Find', Locked = true;

    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Help Apps Events ori", OnGetAppStatus, '', false, false)]
    local procedure OnGetAppStatus(AppId: Guid; Detail: Boolean; var AppStatus: Codeunit "Help App Status ori")
    var
        AppInfo: ModuleInfo;
    begin
        NavApp.GetCurrentModuleInfo(AppInfo);
        if AppId <> AppInfo.Id() then
            exit;
        AppStatus.SetReady(true);
        AppStatus.SetNextStep(FindNextLbl, FindTypeTok, 0);
        AppStatus.AddNote(NoSetupNoteLbl);
    end;
}
