namespace Origo.Bifrost.Dimensions.Test;

using Origo.Bifrost;
using System.TestLibraries.Security.AccessControl;
using System.TestLibraries.Utilities;

/// <summary>
/// Asserts that Bifrost Dimensions makes itself known to Bifrost Foundation's
/// application registry. Foundation shows the setup notifications for the whole family on its
/// own Bifrost Setup page, and it can only report on an application that answers
/// <c>OnRegisterApps</c> - so losing the subscriber would silently drop this app off that page.
/// </summary>
codeunit 98300 "Dimensions Scaffold Tst ori"
{
    Subtype = Test;
    TestPermissions = Restrictive;

    var
        Assert: Codeunit "Library Assert";
        LowerPermissions: Codeunit "Library - Lower Permissions";
        PermissionsMock: Codeunit "Permissions Mock";
        AppUnderTestId: Guid;
        AppNameTok: Label 'Bifrost Dimensions', Locked = true;
        AppIdNotFoundErr: Label 'The test app must depend on %1 for this test to resolve its app id.', Comment = '%1 = the app name', Locked = true;

    /// <summary>Checks the installed app registration through Foundation discovery.</summary>
    [Test]
    procedure Scenario_AC01_AppIsRegistered()
    var
        TempApps: Record "Registered App ori" temporary;
        AppRegistry: Codeunit "App Registry ori";
    begin
        // [GIVEN] The module id of the app under test
        Initialize();

        // [WHEN] Foundation builds the registry of installed Bifrost applications
        AppRegistry.GetApps(TempApps);

        // [THEN] Bifrost Dimensions is in it, under its own module id and name
        Assert.IsTrue(TempApps.Get(AppUnderTestId), 'Bifrost Dimensions should register itself with the Bifrost application registry.');
        Assert.AreEqual(AppNameTok, TempApps."App Name", 'The registry should carry the app display name.');
        Assert.AreEqual(0, TempApps."Setup Page Id", 'This app has no setup page of its own.');
    end;

    /// <summary>Rebuilding the registry retains exactly one entry for this app.</summary>
    [Test]
    procedure Scenario_AC01_RebuildHasNoDuplicates()
    var
        TempApps: Record "Registered App ori" temporary;
        AppRegistry: Codeunit "App Registry ori";
    begin
        // [GIVEN] A populated registry with this app installed.
        Initialize();
        AppRegistry.GetApps(TempApps);

        // [WHEN] Discovery is refreshed for the same installed apps.
        AppRegistry.GetApps(TempApps);

        // [THEN] There is exactly one row for this app, without a fictitious setup page.
        TempApps.SetRange("App Id", AppUnderTestId);
        Assert.AreEqual(1, TempApps.Count(), 'Repeated discovery must not duplicate the application.');
        TempApps.FindFirst();
        Assert.AreEqual(0, TempApps."Setup Page Id", 'The scaffold has no setup page.');
        Assert.IsFalse(TempApps."Http Required", 'Repeated discovery must retain the app HTTP requirement.');
    end;

    /// <summary>Checks that Dimensions does not require HTTP in the English setup registry.</summary>
    [Test]
    procedure Scenario_AC02_AC03_NoHttpRequiredEnglish()
    begin
        // Story #47, AC02/AC03 | Time: neither Today nor WorkDate | Risk: Foundation registry contract.
        VerifyHttpNotRequired(1033);
    end;

    /// <summary>Checks that Dimensions does not require HTTP in the Icelandic setup registry.</summary>
    [Test]
    procedure Scenario_AC02_AC03_NoHttpRequiredIcelandic()
    begin
        // Story #47, AC02/AC03 | Time: neither Today nor WorkDate | Risk: Foundation registry contract.
        VerifyHttpNotRequired(1039);
    end;

    local procedure VerifyHttpNotRequired(LanguageId: Integer)
    var
        TempApps: Record "Registered App ori" temporary;
        AppRegistry: Codeunit "App Registry ori";
        PreviousLanguage: Integer;
    begin
        // [GIVEN] The installed app and the requested setup language.
        Initialize();
        PreviousLanguage := GlobalLanguage();
        GlobalLanguage(LanguageId);

        // [WHEN] Foundation invokes the real registration subscriber.
        AppRegistry.GetApps(TempApps);
        GlobalLanguage(PreviousLanguage);

        // [THEN] The registry excludes Dimensions from the wizard's HTTP prerequisites.
        Assert.IsTrue(TempApps.Get(AppUnderTestId), 'Dimensions must be present in the setup registry.');
        Assert.IsFalse(TempApps."Http Required", 'Dimensions must not require outbound HTTP in either language.');
        Assert.AreEqual(0, TempApps."Setup Page Id", 'Dimensions must not introduce its own setup page.');
    end;

    /// <summary>Exercises licence-administrator setup access in English.</summary>
    [Test]
    procedure Scenario_AC05_LicenceAdmin_OpensReadOnlySetupEnglish()
    begin
        // [SCENARIO] Scaffold: registration preserves the licence-administrator boundary.
        VerifySetupAccess(1033);
    end;

    /// <summary>Exercises licence-administrator setup access in Icelandic.</summary>
    [Test]
    procedure Scenario_AC05_LicenceAdmin_OpensReadOnlySetupIcelandic()
    begin
        // [SCENARIO] Scaffold: registration preserves the licence-administrator boundary.
        VerifySetupAccess(1039);
    end;

    local procedure VerifySetupAccess(LanguageId: Integer)
    var
        BifrostSetup: Record "Setup ori";
        TempApps: Record "Registered App ori" temporary;
        AppRegistry: Codeunit "App Registry ori";
        SetupPage: TestPage "Setup ori";
        TestAppInfo: ModuleInfo;
        Dependency: ModuleDependencyInfo;
        AppId: Guid;
        PreviousLanguage: Integer;
        IsEditable: Boolean;
        CanWriteSetup: Boolean;
        IsRegistered: Boolean;
        HttpRequired: Boolean;
    begin
        // [GIVEN] An installed app and an initialized setup, with permission mocking active.
        Assert.IsTrue(PermissionsMock.IsStarted(), 'The test runner must enable permission mocking.');
        NavApp.GetCurrentModuleInfo(TestAppInfo);
        foreach Dependency in TestAppInfo.Dependencies() do
            if Dependency.Name() = AppNameTok then
                AppId := Dependency.Id();
        Assert.IsFalse(IsNullGuid(AppId), 'The test app must depend on Bifrost Dimensions.');
        BifrostSetup.InsertIfNotExists();
        PreviousLanguage := GlobalLanguage();
        GlobalLanguage(LanguageId);
        LowerPermissions.SetExactPermissionSet('BIFROST LicAdm ori');
        LowerPermissions.AddPermissionSet('Dim Setup Test ori');

        // [WHEN] The real page invokes registration, before any direct registry warm-up.
        SetupPage.OpenView();
        IsEditable := SetupPage.Editable();
        CanWriteSetup := BifrostSetup.WritePermission();
        SetupPage.Close();
        AppRegistry.GetApps(TempApps);
        IsRegistered := TempApps.Get(AppId);
        HttpRequired := TempApps."Http Required";
        LowerPermissions.SetOutsideO365Scope();
        GlobalLanguage(PreviousLanguage);

        // [THEN] Registration succeeds while the administrator boundary remains intact.
        Assert.IsTrue(IsRegistered, 'Bifrost Dimensions must be registered for the licence administrator.');
        Assert.IsFalse(HttpRequired, 'Restricted registration must not require HTTP for Dimensions.');
        Assert.IsFalse(IsEditable, 'A licence administrator must not edit Bifrost Setup.');
        Assert.IsFalse(CanWriteSetup, 'Opening setup must not grant direct setup-write permission.');
    end;

    /// <summary>
    /// Resolves the module id of Bifrost Dimensions from this test app's own dependency
    /// list, so the test never carries a hard-coded guid.
    /// </summary>
    local procedure Initialize()
    var
        TestAppInfo: ModuleInfo;
        Dependency: ModuleDependencyInfo;
    begin
        Clear(AppUnderTestId);
        NavApp.GetCurrentModuleInfo(TestAppInfo);
        foreach Dependency in TestAppInfo.Dependencies() do
            if Dependency.Name() = AppNameTok then
                AppUnderTestId := Dependency.Id();

        if IsNullGuid(AppUnderTestId) then
            Error(AppIdNotFoundErr, AppNameTok);
    end;
}
