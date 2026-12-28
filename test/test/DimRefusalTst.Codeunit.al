namespace Origo.Bifrost.Dimensions.Test;

using Microsoft.Finance.Dimension;
using Microsoft.Finance.GeneralLedger.Ledger;
using Microsoft.Finance.GeneralLedger.Setup;
using Origo.Bifrost;
using Origo.Bifrost.Dimensions;
using System.Security.AccessControl;
using System.TestLibraries.Security.AccessControl;
using System.TestLibraries.Utilities;
using System.Utilities;

/// <summary>
/// Issue #53: each of the seven Dimensions types refuses a caller without the right it needs. The refusal holds no record data,
/// and nothing is written. It names the missing right; the two Setup types answer PermissionDenied and name the permission set
/// to ask for instead (#56). Every test sends the same valid request again with the missing
/// right added and gets Success, so the refusal can only come from that right. All calls go through the public dispatcher.
/// Business Central checks execute on a codeunit only at its first use in a session. The handler test of
/// Dimensions.Entries.Find is therefore the first test here, and this codeunit has a lower number than the other tests that
/// use the handler. Run after such a test it would fail, never pass by mistake.
/// </summary>
codeunit 98301 "Dim Refusal Tst ori"
{
    Subtype = Test;
    TestPermissions = Disabled;
    Permissions = tabledata "G/L Entry" = RIMD,
                  tabledata Dimension = RIMD,
                  tabledata "Dimension Value" = RIMD,
                  tabledata "Dimension Set Entry" = RIMD,
                  tabledata "General Ledger Setup" = RIMD,
                  tabledata "Dimension Corr. Setup ori" = RIMD,
                  tabledata "Dim. Corr. Blocked Dim. ori" = RIMD,
                  tabledata "Dimension Correction ori" = RIMD,
                  tabledata "Dim. Correction Line ori" = RIMD;

    var
        TempSavedBlockedDim: Record "Dim. Corr. Blocked Dim. ori" temporary;
        TempSavedSetup: Record "Dimension Corr. Setup ori" temporary;
        Assert: Codeunit "Library Assert";
        LowerPermissions: Codeunit "Library - Lower Permissions";
        PermissionsMock: Codeunit "Permissions Mock";
        SavedGlobalDim1Code: Code[20];
        SavedShortcutDim1Code: Code[20];
        NewValueCode: Code[20];
        CorrectionNo: Integer;
        EntryNo: Integer;
        Answer: JsonObject;
        LastMessageId: Guid;
        MockWasStarted: Boolean;
        AnsweredTok: Label 'XDIMT53ANSWERED', Locked = true;
        BifrostApiTok: Label 'BIFROST API ori', Locked = true;
        BlockedDimensionTok: Label 'XDIMTB', Locked = true;
        BusinessFullTok: Label 'D365 BUS FULL ACCESS', Locked = true;
        ChangeDeniedEnTok: Label 'You do not have permission to change the dimension correction setup. Nothing was changed.', Locked = true;
        ChangeDeniedIsTok: Label 'Þú hefur ekki heimild til að breyta uppsetningu víddaleiðréttinga. Engu var breytt.', Locked = true;
        DescriptionTok: Label 'XDIMT53 description', Locked = true;
        DimBaseTok: Label 'BIFROST DIM ori', Locked = true;
        DimensionTok: Label 'XDIMT', Locked = true;
        DimFullTok: Label 'BIFROST DIMFull ori', Locked = true;
        DimReadTok: Label 'BIFROST DIMRead ori', Locked = true;
        DocumentTok: Label 'XDIMT-P53', Locked = true;
        FullNextEnTok: Label 'Ask an administrator to assign the BIFROST DIMFull ori permission set.', Locked = true;
        FullNextIsTok: Label 'Biddu kerfisstjóra um að úthluta heimildasamstæðunni BIFROST DIMFull ori.', Locked = true;
        LedgerOnlyTok: Label 'Dim Refusal Test ori', Locked = true;
        LogReasonTok: Label 'XDIMT53 logged reason', Locked = true;
        LogSourceTok: Label 'XDIMT53 logged source', Locked = true;
        LogUserTok: Label 'XDIMT53USER', Locked = true;
        OldValueTok: Label 'XVA53', Locked = true;
        ReadDeniedEnTok: Label 'You do not have permission to read the dimension correction setup.', Locked = true;
        ReadDeniedIsTok: Label 'Þú hefur ekki heimild til að lesa uppsetningu víddaleiðréttinga.', Locked = true;
        ReadNextEnTok: Label 'Ask an administrator to assign the BIFROST DIMRead ori permission set.', Locked = true;
        ReadNextIsTok: Label 'Biddu kerfisstjóra um að úthluta heimildasamstæðunni BIFROST DIMRead ori.', Locked = true;
        UnknownDimensionTok: Label 'XDIMT56NONE', Locked = true;

    // Missing execute right. This test must stay first, see the summary of the codeunit.

    /// <summary>A caller who may read the ledger but holds no Dimensions set is refused at the handler of Dimensions.Entries.Find.</summary>
    [Test]
    procedure Scenario_53AC01_EntriesFind_WithoutHandlerRight_IsRefused()
    var
        Before: Dictionary of [Integer, Text];
        NoParameters: JsonObject;
        Request: JsonObject;
        LedgerIsReadable: Boolean;
        Shown: Text;
    begin
        // [GIVEN] A ledger entry, and a caller with ledger read and Bifrost read but without a Dimensions set
        Initialize();
        Request := RequestFor(Enum::"Message Type ori"::"Dimensions.Entries.Find");
        Assert.IsFalse(GrantsExecute(LedgerOnlyTok, Codeunit::"Dimensions Find Impl ori"), 'The caller must not hold the handler.');
        Assert.IsTrue(GrantsExecute(DimBaseTok, Codeunit::"Dimensions Find Impl ori"), 'The added set must hold the handler.');
        // Bifrost Read does not grant Foundation's own message processing. It is used once with full rights, so the refusal below
        // comes from the Dimensions handler and not from Foundation.
        Assert.AreEqual(AnsweredTok, Call(Enum::"Message Type ori"::"Help.WhoAmI.Get", NoParameters, '', '', '', 1033), 'Foundation must answer.');
        LowerTo(LedgerOnlyTok, '', '');
        LedgerIsReadable := GLEntryIsReadable();
        LowerPermissions.SetOutsideO365Scope();
        Assert.IsTrue(LedgerIsReadable, 'The caller must be able to read the ledger.');
        TakeSnapshot(Before);

        // [WHEN] The caller sends a valid request
        Shown := Call(Enum::"Message Type ori"::"Dimensions.Entries.Find", Request, LedgerOnlyTok, '', '', 1033);

        // [THEN] It is refused, as an Error answer or as a raised error, and the refusal names the handler
        if Shown = AnsweredTok then
            Shown := CheckAnswer(Request, 'BusinessCentralError');
        Assert.IsTrue(Shown.Contains('Dimensions Find Impl ori'), 'The refusal must name the handler: ' + Shown);
        AssertNoRecordData(Request, Shown);
        AssertNothingWritten(Before);

        // [THEN] The same request succeeds with the smallest Dimensions set added
        AssertPermitted(Enum::"Message Type ori"::"Dimensions.Entries.Find", Request, LedgerOnlyTok, DimBaseTok, '');
        Cleanup();
    end;

    // The request check of the Dimensions types (#55). These read the expanded sets, so they do not depend on test order.

    /// <summary>BIFROST DIM ori grants execute on the request check.</summary>
    [Test]
    procedure Scenario_AC01_Issue55_DimSetGrantsRequestCheck()
    begin
        Assert.IsTrue(GrantsExecute(DimBaseTok, Codeunit::"Dim Request Check ori"), 'The set must grant the request check.');
    end;

    /// <summary>BIFROST DIMRead ori grants execute on the request check.</summary>
    [Test]
    procedure Scenario_AC02_Issue55_ReadSetGrantsRequestCheck()
    begin
        Assert.IsTrue(GrantsExecute(DimReadTok, Codeunit::"Dim Request Check ori"), 'The set must grant the request check.');
    end;

    /// <summary>BIFROST DIMFull ori grants execute on the request check.</summary>
    [Test]
    procedure Scenario_AC03_Issue55_FullSetGrantsRequestCheck()
    begin
        Assert.IsTrue(GrantsExecute(DimFullTok, Codeunit::"Dim Request Check ori"), 'The set must grant the request check.');
    end;

    /// <summary>The test set grants no request check, so the first test proves the product grant.</summary>
    [Test]
    procedure Scenario_AC04_Issue55_TestSetHasNoWorkaround()
    begin
        Assert.IsFalse(GrantsExecute(LedgerOnlyTok, Codeunit::"Dim Request Check ori"), 'The test set must not grant the request check.');
    end;

    // Missing table right: the caller has no Dimensions set, or for Dimensions.Entries.Find no ledger right.

    /// <summary>Dimensions.Entries.Find reads only Business Central tables; a caller without them is refused on the ledger table.</summary>
    [Test]
    procedure Scenario_53AC01_EntriesFind_WithoutLedgerRight_IsRefused()
    var
        Request: JsonObject;
        LedgerIsReadable: Boolean;
    begin
        Initialize();
        LowerTo(BifrostApiTok, '', '');
        LedgerIsReadable := GLEntryIsReadable();
        LowerPermissions.SetOutsideO365Scope();
        Assert.IsFalse(LedgerIsReadable, 'The caller must not be able to read the ledger.');
        Request := RequestFor(Enum::"Message Type ori"::"Dimensions.Entries.Find");
        AssertRefused(Enum::"Message Type ori"::"Dimensions.Entries.Find", Request, BifrostApiTok, '', '', 1033, LedgerTables());
        AssertPermitted(Enum::"Message Type ori"::"Dimensions.Entries.Find", Request, BifrostApiTok, BusinessFullTok, DimBaseTok);
        Cleanup();
    end;

    /// <summary>Dimensions.Correction.Get is refused without a Dimensions set.</summary>
    [Test]
    procedure Scenario_53AC01_CorrectionGet_WithoutDimSet_IsRefused()
    begin
        VerifyWithoutDimensionsSet(Enum::"Message Type ori"::"Dimensions.Correction.Get", DimReadTok, 1033);
    end;

    /// <summary>Dimensions.Correction.Preview is refused without a Dimensions set.</summary>
    [Test]
    procedure Scenario_53AC01_CorrectionPreview_WithoutDimSet_IsRefused()
    begin
        VerifyWithoutDimensionsSet(Enum::"Message Type ori"::"Dimensions.Correction.Preview", DimReadTok, 1033);
    end;

    /// <summary>Dimensions.Correction.Run is refused without a Dimensions set.</summary>
    [Test]
    procedure Scenario_53AC01_CorrectionRun_WithoutDimSet_IsRefused()
    begin
        VerifyWithoutDimensionsSet(Enum::"Message Type ori"::"Dimensions.Correction.Run", DimFullTok, 1033);
    end;

    /// <summary>Dimensions.Correction.Undo is refused without a Dimensions set.</summary>
    [Test]
    procedure Scenario_53AC01_CorrectionUndo_WithoutDimSet_IsRefused()
    begin
        VerifyWithoutDimensionsSet(Enum::"Message Type ori"::"Dimensions.Correction.Undo", DimFullTok, 1033);
    end;

    // The two write types that change entries refuse a caller who holds only the Read set.

    /// <summary>Dimensions.Correction.Run is refused for the Read set, and the dimension set its preview step creates is rolled back.</summary>
    [Test]
    procedure Scenario_53AC02_CorrectionRun_ReadSet_IsRefused()
    begin
        VerifyReadSet(Enum::"Message Type ori"::"Dimensions.Correction.Run");
    end;

    /// <summary>Dimensions.Correction.Undo is refused for the Read set.</summary>
    [Test]
    procedure Scenario_53AC02_CorrectionUndo_ReadSet_IsRefused()
    begin
        VerifyReadSet(Enum::"Message Type ori"::"Dimensions.Correction.Undo");
    end;

    // One type in Icelandic.

    /// <summary>Dimensions.Correction.Get is refused in Icelandic as in English.</summary>
    [Test]
    procedure Scenario_53AC05_CorrectionGet_Icelandic_IsRefused()
    begin
        VerifyWithoutDimensionsSet(Enum::"Message Type ori"::"Dimensions.Correction.Get", DimReadTok, 1039);
    end;

    // The two Setup types answer PermissionDenied themselves (#56).

    /// <summary>Dimensions.Setup.Get without a Dimensions set is denied and names the Read set; with the Read set it succeeds.</summary>
    [Test]
    procedure Scenario_AC01_AC02_AC08_Issue56_GetNoSetIsDenied()
    begin
        VerifySetupDenied(Enum::"Message Type ori"::"Dimensions.Setup.Get", '', DimReadTok, 1033, ReadDeniedEnTok, ReadNextEnTok);
    end;

    /// <summary>Dimensions.Setup.Set without a Dimensions set is denied and names the Full set.</summary>
    [Test]
    procedure Scenario_AC03_AC05_Issue56_SetNoSetIsDenied()
    begin
        VerifySetupDenied(Enum::"Message Type ori"::"Dimensions.Setup.Set", '', DimFullTok, 1033, ChangeDeniedEnTok, FullNextEnTok);
    end;

    /// <summary>Dimensions.Setup.Set with the Read set is denied, names the Full set and writes nothing; with the Full set it succeeds.</summary>
    [Test]
    procedure Scenario_AC04_AC05_AC07_AC09_Issue56_SetReadSetIsDenied()
    begin
        VerifySetupDenied(Enum::"Message Type ori"::"Dimensions.Setup.Set", DimReadTok, DimFullTok, 1033, ChangeDeniedEnTok, FullNextEnTok);
    end;

    /// <summary>The right is checked before the request: an unknown dimension code is reported only to a caller who may change the setup.</summary>
    [Test]
    procedure Scenario_AC06_Issue56_DeniedBeforeValidation()
    var
        Request: JsonObject;
    begin
        // [GIVEN] A request with a dimension code that does not exist, and a caller with the Read set
        Initialize();
        Request.ReadFrom(StrSubstNo('{"blockedDimensions":["%1"]}', UnknownDimensionTok));
        AssertSetupRights(Enum::"Message Type ori"::"Dimensions.Setup.Set", DimReadTok);
        // [WHEN/THEN] The caller is denied
        AssertDenied(Enum::"Message Type ori"::"Dimensions.Setup.Set", Request, DimReadTok, 1033, ChangeDeniedEnTok, FullNextEnTok);
        // [THEN] The Full set gets the validation error, so the request is wrong
        Assert.AreEqual(AnsweredTok, Call(Enum::"Message Type ori"::"Dimensions.Setup.Set", Request, BusinessFullTok, BifrostApiTok, DimFullTok, 1033), 'The dispatcher must answer the permitted caller.');
        Assert.AreEqual('RecordNotFound', Answer.GetText('code'), 'The unknown code must be refused for the Full set: ' + Format(Answer));
        Cleanup();
    end;

    /// <summary>The denial of Dimensions.Setup.Get is Icelandic in 1039.</summary>
    [Test]
    procedure Scenario_AC10_AC11_Issue56_GetDenialIcelandic()
    begin
        VerifySetupDenied(Enum::"Message Type ori"::"Dimensions.Setup.Get", '', DimReadTok, 1039, ReadDeniedIsTok, ReadNextIsTok);
    end;

    /// <summary>The denial of Dimensions.Setup.Set is Icelandic in 1039.</summary>
    [Test]
    procedure Scenario_AC12_AC13_Issue56_SetDenialIcelandic()
    begin
        VerifySetupDenied(Enum::"Message Type ori"::"Dimensions.Setup.Set", '', DimFullTok, 1039, ChangeDeniedIsTok, FullNextIsTok);
    end;

    /// <summary>A valid Setup request is denied for the held set and succeeds when the missing set is added.</summary>
    local procedure VerifySetupDenied(MessageType: Enum "Message Type ori"; HeldSet: Code[20]; MissingSet: Code[20]; LanguageId: Integer; ExpectedError: Text; ExpectedNextStep: Text)
    var
        Request: JsonObject;
    begin
        // [GIVEN] Seeded records, a valid request, and a caller without the needed Dimensions set
        Initialize();
        Request := RequestFor(MessageType);
        AssertSetupRights(MessageType, HeldSet);
        // [WHEN/THEN] The request is denied
        AssertDenied(MessageType, Request, HeldSet, LanguageId, ExpectedError, ExpectedNextStep);
        // [THEN] It succeeds when the missing set is added
        AssertPermitted(MessageType, Request, BusinessFullTok, BifrostApiTok, MissingSet);
        Cleanup();
    end;

    /// <summary>The caller reads both setup tables only with a Dimensions set, and never writes them.</summary>
    local procedure AssertSetupRights(MessageType: Enum "Message Type ori"; HeldSet: Code[20])
    var
        BlockedDim: Record "Dim. Corr. Blocked Dim. ori";
        Setup: Record "Dimension Corr. Setup ori";
        CanReadBlocked: Boolean;
        CanReadSetup: Boolean;
        CanWrite: Boolean;
    begin
        LowerTo(BusinessFullTok, BifrostApiTok, HeldSet);
        CanReadSetup := Setup.ReadPermission();
        CanReadBlocked := BlockedDim.ReadPermission();
        CanWrite := Setup.WritePermission() or BlockedDim.WritePermission();
        LowerPermissions.SetOutsideO365Scope();
        Assert.AreEqual(HeldSet <> '', CanReadSetup, 'Read right to the setup before ' + Format(MessageType));
        Assert.AreEqual(HeldSet <> '', CanReadBlocked, 'Read right to the blocked list before ' + Format(MessageType));
        Assert.IsFalse(CanWrite, 'The caller must not write the setup tables.');
    end;

    /// <summary>The answer is PermissionDenied with the two given texts, holds no record data and names no parameter, and nothing is written.</summary>
    local procedure AssertDenied(MessageType: Enum "Message Type ori"; Request: JsonObject; HeldSet: Code[20]; LanguageId: Integer; ExpectedError: Text; ExpectedNextStep: Text)
    var
        Before: Dictionary of [Integer, Text];
        Shown: Text;
    begin
        TakeSnapshot(Before);
        Assert.AreEqual(AnsweredTok, Call(MessageType, Request, BusinessFullTok, BifrostApiTok, HeldSet, LanguageId), 'The dispatcher must answer the refused caller.');
        Shown := CheckAnswer(Request, 'PermissionDenied');
        Assert.AreEqual(ExpectedError, Answer.GetText('error'), 'Error text of the denial');
        Assert.AreEqual(ExpectedNextStep, Answer.GetText('nextStep'), 'Next step of the denial');
        Assert.IsFalse(Answer.Contains('parameter') or Answer.Contains('received') or Answer.Contains('expected'), 'A denial is not about a parameter: ' + Shown);
        AssertNoRecordData(Request, Shown);
        AssertNothingWritten(Before);
        AssertMessageLanguage(LanguageId);
    end;

    /// <summary>The caller has every Business Central right and may run every codeunit; only the Dimensions table right is missing.</summary>
    local procedure VerifyWithoutDimensionsSet(MessageType: Enum "Message Type ori"; MissingSet: Code[20]; LanguageId: Integer)
    var
        Correction: Record "Dimension Correction ori";
        Setup: Record "Dimension Corr. Setup ori";
        Request: JsonObject;
        CanRead: Boolean;
    begin
        // [GIVEN] Seeded records, a valid request, and a caller without a Dimensions set
        Initialize();
        Request := RequestFor(MessageType);
        LowerTo(BusinessFullTok, BifrostApiTok, '');
        CanRead := Setup.ReadPermission() or Correction.ReadPermission();
        LowerPermissions.SetOutsideO365Scope();
        Assert.IsFalse(CanRead, 'The caller must hold no Dimensions table right.');
        // [WHEN/THEN] The request is refused on a Dimensions table
        AssertRefused(MessageType, Request, BusinessFullTok, BifrostApiTok, '', LanguageId, DimensionsTables());
        // [THEN] It succeeds when the missing set is added
        AssertPermitted(MessageType, Request, BusinessFullTok, BifrostApiTok, MissingSet);
        Cleanup();
    end;

    /// <summary>The caller can read all Dimensions tables, but not write them.</summary>
    local procedure VerifyReadSet(MessageType: Enum "Message Type ori")
    var
        Correction: Record "Dimension Correction ori";
        Setup: Record "Dimension Corr. Setup ori";
        Request: JsonObject;
        CanRead: Boolean;
        CanWrite: Boolean;
    begin
        // [GIVEN] Seeded records, a valid request, and a caller with the Read set
        Initialize();
        Request := RequestFor(MessageType);
        LowerTo(BusinessFullTok, BifrostApiTok, DimReadTok);
        CanRead := Setup.ReadPermission() and Correction.ReadPermission();
        CanWrite := Setup.WritePermission() or Correction.WritePermission();
        LowerPermissions.SetOutsideO365Scope();
        Assert.IsTrue(CanRead, 'The Read set must read the Dimensions tables.');
        Assert.IsFalse(CanWrite, 'The Read set must not write the Dimensions tables.');
        // [WHEN/THEN] The request is refused on a Dimensions table
        AssertRefused(MessageType, Request, BusinessFullTok, BifrostApiTok, DimReadTok, 1033, DimensionsTables());
        // [THEN] It succeeds with the Full set
        AssertPermitted(MessageType, Request, BusinessFullTok, BifrostApiTok, DimFullTok);
        Cleanup();
    end;

    local procedure AssertRefused(MessageType: Enum "Message Type ori"; Request: JsonObject; FirstSet: Code[20]; SecondSet: Code[20]; ThirdSet: Code[20]; LanguageId: Integer; ExpectedTables: List of [Integer])
    var
        Before: Dictionary of [Integer, Text];
        TableIsNamed: Boolean;
        TableNo: Integer;
        Shown: Text;
    begin
        TakeSnapshot(Before);
        Shown := Call(MessageType, Request, FirstSet, SecondSet, ThirdSet, LanguageId);
        if Shown = AnsweredTok then
            Shown := CheckAnswer(Request, 'BusinessCentralError');
        // The platform names the right as "TableData <number> <name>" in every language.
        foreach TableNo in ExpectedTables do
            TableIsNamed := TableIsNamed or Shown.Contains('TableData ' + Format(TableNo, 0, 9) + ' ');
        Assert.IsTrue(TableIsNamed, 'The refusal must name the missing table right: ' + Shown);
        AssertNoRecordData(Request, Shown);
        AssertNothingWritten(Before);
        AssertMessageLanguage(LanguageId);
    end;

    local procedure AssertPermitted(MessageType: Enum "Message Type ori"; Request: JsonObject; FirstSet: Code[20]; SecondSet: Code[20]; ThirdSet: Code[20])
    begin
        Assert.AreEqual(AnsweredTok, Call(MessageType, Request, FirstSet, SecondSet, ThirdSet, 1033), 'The dispatcher must answer the permitted caller.');
        Assert.AreEqual('Success', Answer.GetText('status'), 'The same request with the missing right: ' + Format(Answer));
    end;

    /// <summary>Checks status, code and keys of the answer and returns it as text.</summary>
    local procedure CheckAnswer(Request: JsonObject; ExpectedCode: Text): Text
    begin
        Assert.AreEqual('Error', Answer.GetText('status'), 'The request must be refused: ' + Format(Answer));
        Assert.AreEqual(ExpectedCode, Answer.GetText('code'), 'The refusal must be the missing right: ' + Format(Answer));
        AssertRefusalKeys(Answer, Format(Request));
        exit(Format(Answer));
    end;

    /// <summary>Only the keys of a refusal are allowed, at every level. The hint of Foundation holds no digit, so no number, date or amount.</summary>
    local procedure AssertRefusalKeys(Json: JsonObject; RequestText: Text)
    var
        ErrorToken: JsonToken;
        KeyName: Text;
    begin
        foreach KeyName in Json.Keys() do
            case KeyName of
                'status', 'code', 'error', 'parameter', 'expected', 'nextStep':
                    ;
                'received':
                    Assert.IsTrue(RequestText.Contains(Json.GetText(KeyName)), 'Only a sent value may be received: ' + Format(Json));
                'hint':
                    Assert.AreEqual(Json.GetText(KeyName), DelChr(Json.GetText(KeyName), '=', '0123456789'), 'The hint must only point to the help.');
                'errors':
                    foreach ErrorToken in Json.GetArray(KeyName) do
                        AssertRefusalKeys(ErrorToken.AsObject(), RequestText);
                else
                    Assert.Fail('A refusal must not answer with ' + KeyName + ': ' + Format(Json));
            end;
    end;

    /// <summary>No seeded value may be shown unless the caller sent it.</summary>
    local procedure AssertNoRecordData(Request: JsonObject; Shown: Text)
    var
        Marker: Text;
    begin
        foreach Marker in Markers() do
            if not Format(Request).Contains(Marker) then
                Assert.IsFalse(Shown.Contains(Marker), 'The refusal shows ' + Marker + ': ' + Shown);
    end;

    local procedure Markers() Result: List of [Text]
    begin
        Result.Add(DocumentTok);
        Result.Add(DescriptionTok);
        Result.Add(OldValueTok);
        Result.Add(NewValueCode);
        Result.Add(BlockedDimensionTok);
        Result.Add(LogReasonTok);
        Result.Add(LogSourceTok);
        Result.Add(LogUserTok);
        Result.Add(Format(SeededThreshold(), 0, 9));
    end;

    local procedure DimensionsTables() Tables: List of [Integer]
    begin
        Tables.Add(Database::"Dimension Corr. Setup ori");
        Tables.Add(Database::"Dim. Corr. Blocked Dim. ori");
        Tables.Add(Database::"Dimension Correction ori");
        Tables.Add(Database::"Dim. Correction Line ori");
    end;

    local procedure LedgerTables() Tables: List of [Integer]
    begin
        Tables.Add(Database::"G/L Entry");
    end;

    local procedure AssertNothingWritten(Before: Dictionary of [Integer, Text])
    var
        After: Dictionary of [Integer, Text];
        TableNo: Integer;
    begin
        TakeSnapshot(After);
        foreach TableNo in Before.Keys() do
            Assert.AreEqual(Before.Get(TableNo), After.Get(TableNo), 'A refused request must not change table ' + Format(TableNo, 0, 9));
    end;

    /// <summary>Row count of each table a write type can change, and every field and SystemModifiedAt of the rows this test owns.</summary>
    local procedure TakeSnapshot(var Snapshot: Dictionary of [Integer, Text])
    var
        BlockedDim: Record "Dim. Corr. Blocked Dim. ori";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        DimensionSetEntry: Record "Dimension Set Entry";
        GLEntry: Record "G/L Entry";
        Setup: Record "Dimension Corr. Setup ori";
    begin
        GLEntry.SetRange("Document No.", DocumentTok);
        AddToSnapshot(Snapshot, GLEntry);
        Correction.SetFilter("Entry No.", '>=%1', CorrectionNo);
        AddToSnapshot(Snapshot, Correction);
        CorrectionLine.SetFilter("Correction No.", '>=%1', CorrectionNo);
        AddToSnapshot(Snapshot, CorrectionLine);
        AddToSnapshot(Snapshot, Setup);
        AddToSnapshot(Snapshot, BlockedDim);
        DimensionSetEntry.SetRange("Dimension Code", DimensionTok);
        AddToSnapshot(Snapshot, DimensionSetEntry);
    end;

    local procedure AddToSnapshot(var Snapshot: Dictionary of [Integer, Text]; OwnRows: Variant)
    var
        AllRows: RecordRef;
        RecordRef: RecordRef;
        FieldIndex: Integer;
        Rows: TextBuilder;
    begin
        RecordRef.GetTable(OwnRows);
        AllRows.Open(RecordRef.Number());
        Rows.Append(Format(AllRows.Count(), 0, 9));
        if RecordRef.FindSet() then
            repeat
                for FieldIndex := 1 to RecordRef.FieldCount() do
                    if (RecordRef.FieldIndex(FieldIndex).Class() = FieldClass::Normal) and (RecordRef.FieldIndex(FieldIndex).Type() <> FieldType::Blob) then
                        Rows.Append('|' + Format(RecordRef.FieldIndex(FieldIndex).Value(), 0, 9));
                Rows.Append('|' + Format(RecordRef.Field(RecordRef.SystemModifiedAtNo()).Value(), 0, 9));
            until RecordRef.Next() = 0;
        Snapshot.Set(RecordRef.Number(), Rows.ToText());
    end;

    /// <summary>The message row of the last call shows the language it was processed in.</summary>
    local procedure AssertMessageLanguage(LanguageId: Integer)
    var
        MessageRow: RecordRef;
        StoredLanguageId: Integer;
    begin
        // Message ori is internal to Foundation.
        MessageRow.Open(10077897);
        MessageRow.Field(1).SetRange(LastMessageId);
        Assert.IsTrue(MessageRow.FindFirst(), 'The refused call must have left its message row.');
        StoredLanguageId := MessageRow.Field(12).Value();
        Assert.AreEqual(LanguageId, StoredLanguageId, 'Language of the call');
    end;

    /// <summary>Reads the expanded set, with included and excluded sets. Object 0 is a grant on every codeunit.</summary>
    local procedure GrantsExecute(RoleId: Code[20]; CodeunitId: Integer): Boolean
    var
        ExpandedPermission: Record "Expanded Permission";
    begin
        ExpandedPermission.SetRange("Role ID", RoleId);
        Assert.IsFalse(ExpandedPermission.IsEmpty(), 'The permission set must exist: ' + RoleId);
        ExpandedPermission.SetRange("Object Type", ExpandedPermission."Object Type"::Codeunit);
        ExpandedPermission.SetFilter("Object ID", '%1|%2', 0, CodeunitId);
        ExpandedPermission.SetRange("Execute Permission", ExpandedPermission."Execute Permission"::Yes);
        exit(not ExpandedPermission.IsEmpty());
    end;

    local procedure GLEntryIsReadable(): Boolean
    var
        GLEntry: Record "G/L Entry";
    begin
        exit(GLEntry.ReadPermission());
    end;

    local procedure LowerTo(FirstSet: Code[20]; SecondSet: Code[20]; ThirdSet: Code[20])
    begin
        LowerPermissions.SetExactPermissionSet(FirstSet);
        if SecondSet <> '' then
            LowerPermissions.AddPermissionSet(SecondSet);
        if ThirdSet <> '' then
            LowerPermissions.AddPermissionSet(ThirdSet);
    end;

    /// <summary>Sends the request with exactly the given sets, or with full rights when none is given. Returns AnsweredTok when the dispatcher answered, else the raised error.</summary>
    local procedure Call(MessageType: Enum "Message Type ori"; Request: JsonObject; FirstSet: Code[20]; SecondSet: Code[20]; ThirdSet: Code[20]; LanguageId: Integer) ErrorText: Text
    begin
        Assert.IsTrue(PermissionsMock.IsStarted(), 'Permission mocking must be started.');
        Clear(Answer);
        Commit();
        if FirstSet <> '' then
            LowerTo(FirstSet, SecondSet, ThirdSet);
        asserterror InvokeAndStop(MessageType, Request, LanguageId);
        ErrorText := GetLastErrorText();
        LowerPermissions.SetOutsideO365Scope();
    end;

    local procedure InvokeAndStop(MessageType: Enum "Message Type ori"; Request: JsonObject; LanguageId: Integer)
    var
        Dispatcher: Codeunit "Dispatcher ori";
        ResponseBlob: Codeunit "Temp Blob";
        RequestContent: BigText;
        ResponseTime: Duration;
        EmptyTaskId: Guid;
        ResponseStream: InStream;
        ResponseContentType: Text[100];
    begin
        RequestContent.AddText(Format(Request));
        // OmitCommit false, as in a real call: a refused write is handled and rolled back by Foundation.
        Dispatcher.EnqueueAndProcess(MessageType, Enum::"Message Version ori"::"1.0", '', 'XDIMTST', 'application/json', RequestContent, EmptyTaskId, LanguageId, LastMessageId, ResponseBlob, ResponseContentType, ResponseTime);
        ResponseBlob.CreateInStream(ResponseStream, TextEncoding::UTF8);
        Answer.ReadFrom(ResponseStream);
        // A write the type left open must be seen by the comparison, not undone by the error below.
        Commit();
        Error(AnsweredTok);
    end;

    /// <summary>A valid request for the seeded records.</summary>
    local procedure RequestFor(MessageType: Enum "Message Type ori") Request: JsonObject
    begin
        case MessageType of
            MessageType::"Dimensions.Entries.Find":
                Request.ReadFrom(StrSubstNo('{"target":"G/L Entry","entryNos":[%1]}', EntryNo));
            MessageType::"Dimensions.Correction.Get":
                Request.ReadFrom(StrSubstNo('{"correctionNo":%1,"includeLines":true}', CorrectionNo));
            MessageType::"Dimensions.Correction.Preview",
            MessageType::"Dimensions.Correction.Run":
                Request.ReadFrom(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}],"reason":"Refusal test"}', EntryNo, DimensionTok, NewValueCode));
            MessageType::"Dimensions.Correction.Undo":
                Request.ReadFrom(StrSubstNo('{"correctionNo":%1,"reason":"Refusal test"}', CorrectionNo));
            MessageType::"Dimensions.Setup.Set":
                Request.ReadFrom(StrSubstNo('{"backgroundThreshold":654,"requireReason":true,"blockedDimensions":["%1"]}', DimensionTok));
        end;
    end;

    /// <summary>Starts permission mocking when it is not running, saves the setup and seeds the ledger entry, the logged correction and the setup.</summary>
    local procedure Initialize()
    begin
        MockWasStarted := PermissionsMock.IsStarted();
        if not MockWasStarted then
            LowerPermissions.StartLoggingNAVPermissions();
        LowerPermissions.SetOutsideO365Scope();
        SaveSetup();
        // A value no other test has used, so the correction needs a dimension set that does not exist yet.
        NewValueCode := CopyStr('XV' + DelChr(Format(CreateGuid()), '=', '{}-'), 1, MaxStrLen(NewValueCode));
        SeedDimensions();
        SeedLedgerEntryAndCorrection();
        SeedSetup();
        Commit();
    end;

    local procedure SeedDimensions()
    begin
        InsertDimension(DimensionTok);
        InsertDimension(BlockedDimensionTok);
        InsertValue(OldValueTok);
        InsertValue(NewValueCode);
    end;

    /// <summary>The entry has the old value now; the logged correction changed it from no dimensions to the old value, so it can be undone.</summary>
    local procedure SeedLedgerEntryAndCorrection()
    var
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        GLEntry: Record "G/L Entry";
    begin
        if GLEntry.FindLast() then
            EntryNo := GLEntry."Entry No.";
        EntryNo += 1;
        GLEntry.Init();
        GLEntry."Entry No." := EntryNo;
        GLEntry."Document No." := DocumentTok;
        GLEntry."Posting Date" := WorkDate();
        GLEntry.Description := DescriptionTok;
        GLEntry."Global Dimension 1 Code" := OldValueTok;
        GLEntry."Dimension Set ID" := OldDimensionSetId();
        GLEntry.Insert(false);

        if Correction.FindLast() then
            CorrectionNo := Correction."Entry No.";
        CorrectionNo += 1;
        Correction.Init();
        Correction."Entry No." := CorrectionNo;
        Correction.Status := Correction.Status::Completed;
        Correction."User ID" := LogUserTok;
        Correction."Created At" := CurrentDateTime();
        Correction.Reason := LogReasonTok;
        Correction.Source := LogSourceTok;
        Correction."Row Count" := 1;
        Correction.Insert(false);
        CorrectionLine.Init();
        CorrectionLine."Correction No." := CorrectionNo;
        CorrectionLine."Line No." := 1;
        CorrectionLine."Table No." := Database::"G/L Entry";
        CorrectionLine."Record SystemId" := GLEntry.SystemId;
        CorrectionLine."Key Text" := Format(EntryNo, 0, 9);
        CorrectionLine."New Dimension Set ID" := GLEntry."Dimension Set ID";
        CorrectionLine.Insert(false);
    end;

    local procedure SeedSetup()
    var
        BlockedDim: Record "Dim. Corr. Blocked Dim. ori";
        GeneralLedgerSetup: Record "General Ledger Setup";
        Setup: Record "Dimension Corr. Setup ori";
    begin
        Setup.DeleteAll(false);
        Setup.Init();
        Setup."Background Threshold" := SeededThreshold();
        Setup."Require Reason" := false;
        Setup.Insert(false);
        BlockedDim.DeleteAll(false);
        BlockedDim.Init();
        BlockedDim."Dimension Code" := BlockedDimensionTok;
        BlockedDim.Insert(false);
        GeneralLedgerSetup.Get();
        GeneralLedgerSetup."Global Dimension 1 Code" := DimensionTok;
        GeneralLedgerSetup."Shortcut Dimension 1 Code" := DimensionTok;
        GeneralLedgerSetup.Modify(false);
    end;

    local procedure SeededThreshold(): Integer
    begin
        exit(7391);
    end;

    local procedure SaveSetup()
    var
        BlockedDim: Record "Dim. Corr. Blocked Dim. ori";
        GeneralLedgerSetup: Record "General Ledger Setup";
        Setup: Record "Dimension Corr. Setup ori";
    begin
        GeneralLedgerSetup.Get();
        SavedGlobalDim1Code := GeneralLedgerSetup."Global Dimension 1 Code";
        SavedShortcutDim1Code := GeneralLedgerSetup."Shortcut Dimension 1 Code";
        TempSavedSetup.DeleteAll(false);
        if Setup.FindFirst() then begin
            TempSavedSetup := Setup;
            TempSavedSetup.Insert(false);
        end;
        TempSavedBlockedDim.DeleteAll(false);
        if BlockedDim.FindSet() then
            repeat
                TempSavedBlockedDim := BlockedDim;
                TempSavedBlockedDim.Insert(false);
            until BlockedDim.Next() = 0;
    end;

    /// <summary>Removes the seeded rows, restores the setup and leaves permission mocking as it was. Dimension sets stay: they are shared and never deleted.</summary>
    local procedure Cleanup()
    var
        BlockedDim: Record "Dim. Corr. Blocked Dim. ori";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        GeneralLedgerSetup: Record "General Ledger Setup";
        GLEntry: Record "G/L Entry";
        Setup: Record "Dimension Corr. Setup ori";
    begin
        GLEntry.SetRange("Document No.", DocumentTok);
        GLEntry.DeleteAll(false);
        CorrectionLine.SetFilter("Correction No.", '>=%1', CorrectionNo);
        CorrectionLine.DeleteAll(false);
        Correction.SetFilter("Entry No.", '>=%1', CorrectionNo);
        Correction.DeleteAll(false);
        Setup.DeleteAll(false);
        if TempSavedSetup.FindFirst() then begin
            Setup := TempSavedSetup;
            Setup.Insert(false);
        end;
        BlockedDim.DeleteAll(false);
        if TempSavedBlockedDim.FindSet() then
            repeat
                BlockedDim := TempSavedBlockedDim;
                BlockedDim.Insert(false);
            until TempSavedBlockedDim.Next() = 0;
        GeneralLedgerSetup.Get();
        GeneralLedgerSetup."Global Dimension 1 Code" := SavedGlobalDim1Code;
        GeneralLedgerSetup."Shortcut Dimension 1 Code" := SavedShortcutDim1Code;
        GeneralLedgerSetup.Modify(false);
        if not MockWasStarted then
            LowerPermissions.StopLoggingNAVPermissions();
    end;

    local procedure InsertDimension(DimensionCode: Code[20])
    var
        Dimension: Record Dimension;
    begin
        if Dimension.Get(DimensionCode) then
            exit;
        Dimension.Init();
        Dimension.Code := DimensionCode;
        Dimension.Name := DimensionCode;
        Dimension.Insert(false);
    end;

    local procedure InsertValue(ValueCode: Code[20])
    var
        DimensionValue: Record "Dimension Value";
    begin
        if DimensionValue.Get(DimensionTok, ValueCode) then
            exit;
        DimensionValue.Init();
        DimensionValue."Dimension Code" := DimensionTok;
        DimensionValue.Code := ValueCode;
        DimensionValue.Insert(true);
    end;

    local procedure OldDimensionSetId(): Integer
    var
        TempDimensionSetEntry: Record "Dimension Set Entry" temporary;
        DimensionValue: Record "Dimension Value";
        DimensionManagement: Codeunit DimensionManagement;
    begin
        DimensionValue.Get(DimensionTok, OldValueTok);
        TempDimensionSetEntry.Init();
        TempDimensionSetEntry."Dimension Code" := DimensionValue."Dimension Code";
        TempDimensionSetEntry."Dimension Value Code" := DimensionValue.Code;
        TempDimensionSetEntry."Dimension Value ID" := DimensionValue."Dimension Value ID";
        TempDimensionSetEntry.Insert();
        exit(DimensionManagement.GetDimensionSetID(TempDimensionSetEntry));
    end;
}
