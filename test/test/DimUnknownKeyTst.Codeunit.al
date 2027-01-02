namespace Origo.Bifrost.Dimensions.Test;

using Microsoft.Finance.Dimension;
using Microsoft.Finance.GeneralLedger.Ledger;
using Microsoft.Manufacturing.Document;
using Microsoft.Sales.History;
using Origo.Bifrost;
using Origo.Bifrost.Dimensions;
using System.TestLibraries.Security.AccessControl;
using System.TestLibraries.Utilities;
using System.Utilities;

/// <summary>
/// Tests entryNos with keys that do not exist or are not entry numbers (#52): Preview and Run refuse the whole request, Find refuses a
/// malformed entry number, and a background run fails when a selected row is gone. Also entryNos or a key of the wrong JSON type (#64). Requests go through the dispatcher in English and Icelandic.
/// </summary>
codeunit 98304 "Dim Unknown Key Tst ori"
{
    Subtype = Test;
    TestPermissions = Disabled;
    Permissions = tabledata "G/L Entry" = RIMD,
                  tabledata "Sales Invoice Header" = RIMD,
                  tabledata "Production Order" = RIMD,
                  tabledata Dimension = RIMD,
                  tabledata "Dimension Value" = RIMD,
                  tabledata "Dimension Set Entry" = RIMD,
                  tabledata "Dimension Corr. Setup ori" = RIMD,
                  tabledata "Dimension Correction ori" = RIMD,
                  tabledata "Dim. Correction Line ori" = RIMD;

    var
        Assert: Codeunit "Library Assert";
        DimensionTok: Label 'XDIMK', Locked = true;
        ValueATok: Label 'XKA', Locked = true;
        ValueBTok: Label 'XKB', Locked = true;
        DocumentTok: Label 'XDIMK-001', Locked = true;
        BodyTok: Label '{"selection":[%1],"changes":[{"code":"XDIMK","action":"set","value":"XKB"}],"reason":"Issue 52"%2}', Locked = true;
        RemoveBodyTok: Label '{"selection":[%1],"changes":[{"code":"XDIMK","action":"remove"}],"reason":"Issue 52"}', Locked = true;
        ItemTok: Label '{"target":"%1","entryNos":[%2]}', Locked = true;
        ReadWhenTok: Label 'With strict true, the request data has a key that this type does not declare. Without strict the same key only gives a warning with this code in warnings[], and the answer is otherwise unchanged.', Locked = true;
        WriteWhenTok: Label 'The request data has a key that this type does not declare, also with strict false. Nothing was executed. parameter names the key; with two or more unknown keys the code is the same and errors[] lists each one.', Locked = true;
        TopLevelTok: Label ' Only keys at the top level of data are checked.', Locked = true;
        FixTok: Label 'Remove the key or use the declared name; see the parameters chapter.', Locked = true;
        NotAListTok: Label '{"target":"%1","entryNos":%2}', Locked = true;

    /// <summary>AC1: an entry number without a row is RecordNotFound, in English and Icelandic, without rows and previewToken.</summary>
    [Test]
    procedure Scenario_52AC1_PreviewAbsentEntryIsRefused()
    var
        Reply: JsonObject;
        AbsentNo: Integer;
        SavedLanguage: Integer;
    begin
        // [GIVEN] An entry number above the last G/L entry
        Initialize();
        SeedGLEntry();
        AbsentNo := AbsentEntryNo();
        SavedLanguage := GlobalLanguage();
        // [WHEN] Previewing it in English [THEN] The key is named and valid keys are pointed to
        GlobalLanguage(1033);
        Reply := InvokePreview(StrSubstNo(BodyTok, GLItem(Format(AbsentNo, 0, 9)), ''));
        AssertUnknownKey(Reply, 'selection[1].entryNos[1]', Format(AbsentNo, 0, 9));
        AssertContains(Reply.GetText('error'), 'does not exist');
        AssertContains(Reply.GetText('nextStep'), 'Find valid keys');
        // [WHEN] Previewing it in Icelandic [THEN] The same refusal is in Icelandic
        GlobalLanguage(1039);
        Reply := InvokePreview(StrSubstNo(BodyTok, GLItem(Format(AbsentNo, 0, 9)), ''));
        GlobalLanguage(SavedLanguage);
        AssertUnknownKey(Reply, 'selection[1].entryNos[1]', Format(AbsentNo, 0, 9));
        AssertContains(Reply.GetText('error'), 'er ekki til');
        AssertContains(Reply.GetText('nextStep'), 'Finndu gilda lykla');
        Cleanup();
    end;

    /// <summary>AC1: one absent key among existing keys refuses the whole preview; allowPartial does not change that.</summary>
    [Test]
    procedure Scenario_52AC1_PreviewMixedKeysAreRefused()
    var
        Reply: JsonObject;
        Keys: Text;
        AbsentText: Text;
        EntryNo: Integer;
    begin
        Initialize();
        EntryNo := SeedGLEntry();
        AbsentText := Format(AbsentEntryNo(), 0, 9);
        Keys := Format(EntryNo, 0, 9) + ',' + AbsentText;
        Reply := InvokePreview(StrSubstNo(BodyTok, GLItem(Keys), ''));
        AssertUnknownKey(Reply, 'selection[1].entryNos[2]', AbsentText);
        Reply := InvokePreview(StrSubstNo(BodyTok, GLItem(Keys), ',"allowPartial":true'));
        AssertUnknownKey(Reply, 'selection[1].entryNos[2]', AbsentText);
        Cleanup();
    end;

    /// <summary>AC1: every bad key is listed with its own index, together with the other problems of the request.</summary>
    [Test]
    procedure Scenario_52AC1_EveryBadKeyIsListed()
    var
        Reply: JsonObject;
        AbsentText: Text;
        EntryNo: Integer;
    begin
        Initialize();
        EntryNo := SeedGLEntry();
        AbsentText := Format(AbsentEntryNo(), 0, 9);
        Reply := InvokePreview(StrSubstNo(BodyTok, GLItem(AbsentText + ',' + Format(EntryNo, 0, 9) + ',"x",null') + ',' + StrSubstNo(ItemTok, 'Sales Invoice', '"XDIMK-NONE"'), ',"maxRows":0'));
        Assert.AreEqual('MultipleErrors', Reply.GetText('code'), 'Collected: ' + Format(Reply));
        Assert.AreEqual(5, Reply.GetArray('errors').Count(), 'Every problem: ' + Format(Reply));
        AssertCollected(Reply, 0, 'RecordNotFound', 'selection[1].entryNos[1]', AbsentText);
        AssertCollected(Reply, 1, 'InvalidParameterFormat', 'selection[1].entryNos[3]', 'x');
        AssertCollected(Reply, 2, 'InvalidParameter', 'selection[1].entryNos[4]', 'null');
        AssertCollected(Reply, 3, 'RecordNotFound', 'selection[2].entryNos[1]', 'XDIMK-NONE');
        AssertCollected(Reply, 4, 'InvalidParameter', 'maxRows', '0');
        AssertNoPreview(Reply);
        Cleanup();
    end;

    /// <summary>AC2: Run refuses an absent key, alone and mixed, and writes neither the existing row nor a correction log entry.</summary>
    [Test]
    procedure Scenario_52AC2_RunAbsentEntryWritesNothing()
    var
        Reply: JsonObject;
        AbsentText: Text;
        EntryNo: Integer;
        LastCorrectionNo: Integer;
    begin
        Initialize();
        EntryNo := SeedGLEntry();
        AbsentText := Format(AbsentEntryNo(), 0, 9);
        LastCorrectionNo := LastCorrection();
        Reply := InvokeRun(StrSubstNo(BodyTok, GLItem(AbsentText), ''));
        AssertUnknownKey(Reply, 'selection[1].entryNos[1]', AbsentText);
        Reply := InvokeRun(StrSubstNo(BodyTok, GLItem(Format(EntryNo, 0, 9) + ',' + AbsentText), ',"allowPartial":true'));
        AssertUnknownKey(Reply, 'selection[1].entryNos[2]', AbsentText);
        AssertNothingWritten(EntryNo, LastCorrectionNo);
        Cleanup();
    end;

    /// <summary>AC2: a row that is gone since the preview is RecordNotFound, not a stale token.</summary>
    [Test]
    procedure Scenario_52AC2_RunAfterRowIsGoneNamesTheKey()
    var
        GLEntry: Record "G/L Entry";
        Reply: JsonObject;
        Keys: Text;
        Token: Text;
        FirstNo: Integer;
        SecondNo: Integer;
        LastCorrectionNo: Integer;
    begin
        // [GIVEN] A preview of two entries, then the second one is gone
        Initialize();
        FirstNo := SeedGLEntry();
        SecondNo := SeedGLEntry();
        LastCorrectionNo := LastCorrection();
        Keys := Format(FirstNo, 0, 9) + ',' + Format(SecondNo, 0, 9);
        Reply := InvokePreview(StrSubstNo(BodyTok, GLItem(Keys), ''));
        AssertSuccess(Reply);
        Token := Reply.GetText('previewToken');
        GLEntry.Get(SecondNo);
        GLEntry.Delete(false);
        // [WHEN] Running with the token
        Reply := InvokeRun(StrSubstNo(BodyTok, GLItem(Keys), ',"previewToken":"' + Token + '"'));
        // [THEN] The missing key is named and nothing is written
        AssertUnknownKey(Reply, 'selection[1].entryNos[2]', Format(SecondNo, 0, 9));
        AssertNothingWritten(FirstNo, LastCorrectionNo);
        Cleanup();
    end;

    /// <summary>AC3: Find, Preview and Run refuse a ledger key that is not a whole number, in English and Icelandic.</summary>
    [Test]
    procedure Scenario_52AC3_MalformedEntryNumberIsRefused()
    var
        LastCorrectionNo: Integer;
        SavedLanguage: Integer;
    begin
        Initialize();
        LastCorrectionNo := LastCorrection();
        SavedLanguage := GlobalLanguage();
        GlobalLanguage(1033);
        AssertMalformed('"x"', 'x', 'whole number');
        AssertMalformed('""', '', 'whole number');
        AssertMalformed('1.5', '1.5', 'whole number');
        AssertMalformed('"1,5"', '1,5', 'whole number');
        AssertMalformed('true', 'true', 'whole number');
        AssertMalformed('99999999999', '99999999999', 'whole number');
        AssertMalformed('"1|2"', '1|2', 'whole number');
        GlobalLanguage(1039);
        AssertMalformed('"x"', 'x', 'heiltala');
        AssertMalformed('"1.000"', '1.000', 'heiltala');
        GlobalLanguage(SavedLanguage);
        Assert.AreEqual(LastCorrectionNo, LastCorrection(), 'No correction is logged');
        Cleanup();
    end;

    /// <summary>AC4: numeric, numeric text and document number keys that exist still succeed in all three types.</summary>
    [Test]
    procedure Scenario_52AC4_ExistingKeysSucceed()
    var
        GLEntry: Record "G/L Entry";
        Reply: JsonObject;
        EntryText: Text;
        EntryNo: Integer;
    begin
        Initialize();
        EntryNo := SeedGLEntry();
        EntryText := Format(EntryNo, 0, 9);
        SeedSalesInvoice();
        Reply := InvokeFind('{"target":"G/L Entry","entryNos":[' + EntryText + ',"' + EntryText + '"]}');
        AssertSuccess(Reply);
        Reply := InvokePreview(StrSubstNo(BodyTok, GLItem(EntryText), ''));
        AssertSuccess(Reply);
        Assert.AreEqual(1, Reply.GetInteger('okCount'), 'Number: ' + Format(Reply));
        Reply := InvokePreview(StrSubstNo(BodyTok, StrSubstNo(ItemTok, 'Sales Invoice', '"' + DocumentTok + '"'), ''));
        AssertSuccess(Reply);
        Assert.AreEqual(1, Reply.GetInteger('okCount'), 'Document number: ' + Format(Reply));
        Reply := InvokeRun(StrSubstNo(BodyTok, GLItem('"' + EntryText + '"'), ''));
        AssertSuccess(Reply);
        Assert.AreEqual(1, Reply.GetInteger('rowCount'), 'Number as text: ' + Format(Reply));
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(ValueBTok), GLEntry."Dimension Set ID", 'The entry is corrected');
        DeleteCorrection(Reply.GetInteger('correctionNo'));
        Cleanup();
    end;

    /// <summary>Clarification 5: a document key without a row, or longer than the key field, is RecordNotFound in Preview.</summary>
    [Test]
    procedure Scenario_52Q5_UnknownDocumentKeyIsRefused()
    begin
        Initialize();
        AssertUnknownKey(InvokePreview(StrSubstNo(BodyTok, StrSubstNo(ItemTok, 'Sales Invoice', '"XDIMK-NONE"'), '')), 'selection[1].entryNos[1]', 'XDIMK-NONE');
        AssertUnknownKey(InvokePreview(StrSubstNo(BodyTok, StrSubstNo(ItemTok, 'Sales Invoice', '"XDIMK-LONGER-THAN-THE-KEY-FIELD"'), '')), 'selection[1].entryNos[1]', 'XDIMK-LONGER-THAN-THE-KEY-FIELD');
        Cleanup();
    end;

    /// <summary>Clarification 5: a production order that is not finished is RecordNotFound with its own next step; a finished one succeeds.</summary>
    [Test]
    procedure Scenario_52Q5_UnfinishedProductionOrderIsRefused()
    var
        ProductionOrder: Record "Production Order";
        Reply: JsonObject;
        Body: Text;
        SavedLanguage: Integer;
    begin
        // [GIVEN] A released production order
        Initialize();
        ProductionOrder.Init();
        ProductionOrder.Status := ProductionOrder.Status::Released;
        ProductionOrder."No." := CopyStr(DocumentTok, 1, MaxStrLen(ProductionOrder."No."));
        ProductionOrder."Dimension Set ID" := DimensionSetFor(ValueATok);
        ProductionOrder.Insert(false);
        Body := StrSubstNo(BodyTok, StrSubstNo(ItemTok, 'Production Order', '"' + DocumentTok + '"'), '');
        // [THEN] The next step says that it must be finished, in both languages
        SavedLanguage := GlobalLanguage();
        GlobalLanguage(1033);
        Reply := InvokePreview(Body);
        AssertUnknownKey(Reply, 'selection[1].entryNos[1]', DocumentTok);
        AssertContains(Reply.GetText('nextStep'), 'Only finished production orders');
        GlobalLanguage(1039);
        Reply := InvokePreview(Body);
        GlobalLanguage(SavedLanguage);
        AssertUnknownKey(Reply, 'selection[1].entryNos[1]', DocumentTok);
        AssertContains(Reply.GetText('nextStep'), 'framleiðslupantanir sem er lokið');
        // [GIVEN] The order is finished [THEN] It can be selected
        ProductionOrder.Delete(false);
        ProductionOrder.Status := ProductionOrder.Status::Finished;
        ProductionOrder.Insert(false);
        AssertSuccess(InvokePreview(Body));
        Cleanup();
    end;

    /// <summary>Clarification 5: Find is a search, so a well-formed key without a row is Success with rowCount 0.</summary>
    [Test]
    procedure Scenario_52Q5_FindAbsentEntryIsEmpty()
    var
        Reply: JsonObject;
    begin
        Initialize();
        Reply := InvokeFind('{"target":"G/L Entry","entryNos":[' + Format(AbsentEntryNo(), 0, 9) + ']}');
        AssertSuccess(Reply);
        Assert.AreEqual(0, Reply.GetInteger('rowCount'), 'No rows: ' + Format(Reply));
        Reply := InvokeFind('{"target":"Sales Invoice","entryNos":["x"]}');
        AssertSuccess(Reply);
        Assert.AreEqual(0, Reply.GetInteger('rowCount'), 'A document takes any text key: ' + Format(Reply));
        Cleanup();
    end;

    /// <summary>Clarification 4: a background correction whose row is gone is Failed, names the key and writes nothing.</summary>
    [Test]
    procedure Scenario_52Q4_BackgroundNamesTheMissingKey()
    var
        SavedLanguage: Integer;
    begin
        SavedLanguage := GlobalLanguage();
        GlobalLanguage(1033);
        VerifyBackgroundNamesTheMissingKey('no longer exist');
        GlobalLanguage(1039);
        VerifyBackgroundNamesTheMissingKey('ekki lengur til');
        GlobalLanguage(SavedLanguage);
    end;

    local procedure VerifyBackgroundNamesTheMissingKey(ExpectedText: Text)
    var
        Setup: Record "Dimension Corr. Setup ori";
        SavedSetup: Record "Dimension Corr. Setup ori";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        GLEntry: Record "G/L Entry";
        Background: Codeunit "Dim Corr Background ori";
        SkipTask: Codeunit "Dim Corr Skip Task Sub ori";
        Reply: JsonObject;
        FirstNo: Integer;
        SecondNo: Integer;
        HadSetup: Boolean;
    begin
        // [GIVEN] A queued correction of two entries, then the second one is gone
        Initialize();
        FirstNo := SeedGLEntry();
        SecondNo := SeedGLEntry();
        HadSetup := SavedSetup.FindFirst();
        AssertSuccess(Invoke(Enum::"Message Type ori"::"Dimensions.Setup.Set", '{"backgroundThreshold":1}'));
        BindSubscription(SkipTask);
        Reply := InvokeRun(StrSubstNo(BodyTok, GLItem(Format(FirstNo, 0, 9) + ',' + Format(SecondNo, 0, 9)), ''));
        UnbindSubscription(SkipTask);
        Setup.FindFirst();
        if HadSetup then begin
            Setup."Background Threshold" := SavedSetup."Background Threshold";
            Setup.Modify(false);
        end else
            Setup.Delete(false);
        Assert.AreEqual('Running', Reply.GetText('status'), 'Queued: ' + Format(Reply));
        GLEntry.Get(SecondNo);
        GLEntry.Delete(false);
        // [WHEN] The task runs
        Assert.IsFalse(Background.Process(Reply.GetInteger('correctionNo'), 1), 'The task refused');
        // [THEN] The correction is Failed with the key, and the other entry is untouched
        Correction.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(Correction.Status::Failed, Correction.Status, 'Log status');
        AssertContains(Correction.Error, ExpectedText);
        AssertContains(Correction.Error, 'G/L Entry ' + Format(SecondNo, 0, 9));
        CorrectionLine.SetRange("Correction No.", Correction."Entry No.");
        Assert.IsTrue(CorrectionLine.IsEmpty(), 'Nothing logged');
        GLEntry.Get(FirstNo);
        Assert.AreEqual(DimensionSetFor(ValueATok), GLEntry."Dimension Set ID", 'Row untouched');
        DeleteCorrection(Correction."Entry No.");
        Cleanup();
        Commit();
    end;

    /// <summary>AC5: the errors chapters list the new refusals.</summary>
    [Test]
    procedure Scenario_52AC5_HelpListsTheErrors()
    var
        FindImpl: Codeunit "Dimensions Find Impl ori";
        PreviewImpl: Codeunit "Dim Corr Preview Impl ori";
        RunImpl: Codeunit "Dim Corr Run Impl ori";
        FindErrors: JsonArray;
        PreviewErrors: JsonArray;
        RunErrors: JsonArray;
    begin
        FindImpl.GetErrors(FindErrors);
        PreviewImpl.GetErrors(PreviewErrors);
        RunImpl.GetErrors(RunErrors);
        AssertContains(ErrorHelp(FindErrors, 'InvalidParameterFormat'), 'not a whole number');
        AssertContains(ErrorHelp(PreviewErrors, 'InvalidParameterFormat'), 'not a whole number');
        AssertContains(ErrorHelp(RunErrors, 'InvalidParameterFormat'), 'not a whole number');
        AssertContains(ErrorHelp(PreviewErrors, 'RecordNotFound'), 'entryNos');
        AssertContains(ErrorHelp(RunErrors, 'RecordNotFound'), 'entryNos');
    end;

    /// <summary>#63: the errors chapter of every type lists UnknownParameter once, with the same English row in English and Icelandic.</summary>
    [Test]
    procedure Scenario_63_HelpListsUnknownParameter()
    var
        SavedLanguage: Integer;
        Language: Integer;
    begin
        SavedLanguage := GlobalLanguage();
        foreach Language in LanguageIds() do begin
            GlobalLanguage(Language);
            AssertReadRow(Enum::"Message Type ori"::"Dimensions.Entries.Find", '');
            AssertReadRow(Enum::"Message Type ori"::"Dimensions.Correction.Get", '');
            AssertReadRow(Enum::"Message Type ori"::"Dimensions.Correction.Preview", TopLevelTok);
            AssertReadRow(Enum::"Message Type ori"::"Dimensions.Setup.Get", '');
            AssertWriteRow(Enum::"Message Type ori"::"Dimensions.Correction.Run", TopLevelTok);
            AssertWriteRow(Enum::"Message Type ori"::"Dimensions.Correction.Undo", '');
            AssertWriteRow(Enum::"Message Type ori"::"Dimensions.Setup.Set", '');
        end;
        GlobalLanguage(SavedLanguage);
    end;

    local procedure LanguageIds() Result: List of [Integer]
    begin
        Result.Add(1033);
        Result.Add(1039);
    end;

    local procedure AssertReadRow(MessageType: Enum "Message Type ori"; Suffix: Text)
    begin
        AssertUnknownParameterRow(MessageType, ReadWhenTok + Suffix);
    end;

    local procedure AssertWriteRow(MessageType: Enum "Message Type ori"; Suffix: Text)
    begin
        AssertUnknownParameterRow(MessageType, WriteWhenTok + Suffix);
    end;

    local procedure AssertUnknownParameterRow(MessageType: Enum "Message Type ori"; ExpectedWhen: Text)
    var
        Contracts: Codeunit "Msg Contract Mgt ori";
        Contract: JsonObject;
        Item: JsonToken;
        Row: JsonObject;
        Found: Integer;
    begin
        Contracts.GetContract(MessageType, Contract);
        foreach Item in Contract.GetArray('errors') do
            if Item.AsObject().GetText('code') = 'UnknownParameter' then begin
                Row := Item.AsObject();
                Found += 1;
            end;
        Assert.AreEqual(1, Found, 'UnknownParameter rows of ' + Format(MessageType));
        Assert.AreEqual(ExpectedWhen, Row.GetText('when'), 'When of ' + Format(MessageType));
        Assert.AreEqual(FixTok, Row.GetText('fix'), 'Fix of ' + Format(MessageType));
    end;

    /// <summary>A user with only the Dimensions read role and the base-application read role gets the same refusal and the same success.</summary>
    [Test]
    procedure Permissions_52_ReadRoleGetsTheRefusal()
    var
        LowerPermissions: Codeunit "Library - Lower Permissions";
        Refused: JsonObject;
        Found: JsonObject;
        AbsentText: Text;
        EntryNo: Integer;
    begin
        Initialize();
        EntryNo := SeedGLEntry();
        AbsentText := Format(AbsentEntryNo(), 0, 9);
        LowerPermissions.SetExactPermissionSet('BIFROST DIMRead ori');
        LowerPermissions.AddPermissionSet('D365 READ');
        LowerPermissions.AddPermissionSet('Dim Setup Test ori');
        Refused := InvokeSync(Enum::"Message Type ori"::"Dimensions.Correction.Preview", StrSubstNo(BodyTok, GLItem(AbsentText), ''));
        Found := InvokeSync(Enum::"Message Type ori"::"Dimensions.Correction.Preview", StrSubstNo(RemoveBodyTok, GLItem(Format(EntryNo, 0, 9))));
        LowerPermissions.SetOutsideO365Scope();
        AssertUnknownKey(Refused, 'selection[1].entryNos[1]', AbsentText);
        AssertSuccess(Found);
        Cleanup();
    end;

    /// <summary>#64: entryNos that is text, a number, an object or null is InvalidParameterFormat in Preview and Run, in English and Icelandic.</summary>
    [Test]
    procedure Scenario_64_EntryNosThatIsNotAListIsRefused()
    var
        LastCorrectionNo: Integer;
        SavedLanguage: Integer;
    begin
        // [GIVEN] A request whose entryNos is not a list
        Initialize();
        LastCorrectionNo := LastCorrection();
        SavedLanguage := GlobalLanguage();
        // [WHEN] Previewing and running it in English [THEN] The parameter is named and no platform error is raised
        GlobalLanguage(1033);
        AssertNotAList('""', '', 'selection[1].entryNos has the wrong type.', 'an array');
        AssertNotAList('"abc"', 'abc', 'selection[1].entryNos has the wrong type.', 'an array');
        AssertNotAList('5', '5', 'selection[1].entryNos has the wrong type.', 'an array');
        AssertNotAList('{}', '{}', 'selection[1].entryNos has the wrong type.', 'an array');
        AssertNotAList('null', 'null', 'selection[1].entryNos has the wrong type.', 'an array');
        // [WHEN] The same in Icelandic [THEN] The same refusal is in Icelandic
        GlobalLanguage(1039);
        AssertNotAList('""', '', 'selection[1].entryNos er af röngu tagi.', 'fylki');
        AssertNotAList('"abc"', 'abc', 'selection[1].entryNos er af röngu tagi.', 'fylki');
        AssertNotAList('5', '5', 'selection[1].entryNos er af röngu tagi.', 'fylki');
        AssertNotAList('{}', '{}', 'selection[1].entryNos er af röngu tagi.', 'fylki');
        AssertNotAList('null', 'null', 'selection[1].entryNos er af röngu tagi.', 'fylki');
        GlobalLanguage(SavedLanguage);
        Assert.AreEqual(LastCorrectionNo, LastCorrection(), 'No correction is logged');
        Cleanup();
    end;

    /// <summary>#64: a wrong entryNos gives one error for the item and is collected with the other problems of the request.</summary>
    [Test]
    procedure Scenario_64_EntryNosThatIsNotAListIsCollected()
    var
        Reply: JsonObject;
    begin
        Initialize();
        Reply := InvokePreview(StrSubstNo(BodyTok, StrSubstNo(NotAListTok, 'G/L Entry', '5'), ',"maxRows":0'));
        Assert.AreEqual('MultipleErrors', Reply.GetText('code'), 'Collected: ' + Format(Reply));
        Assert.AreEqual(2, Reply.GetArray('errors').Count(), 'Every problem: ' + Format(Reply));
        AssertCollected(Reply, 0, 'InvalidParameterFormat', 'selection[1].entryNos', '5');
        AssertCollected(Reply, 1, 'InvalidParameter', 'maxRows', '0');
        AssertNoPreview(Reply);
        Cleanup();
    end;

    /// <summary>#64: a key in entryNos that is an object or a list is InvalidParameter, as a null key is, in Find, Preview and Run.</summary>
    [Test]
    procedure Scenario_64_KeyThatIsAnObjectOrAListIsRefused()
    var
        LastCorrectionNo: Integer;
        SavedLanguage: Integer;
    begin
        Initialize();
        LastCorrectionNo := LastCorrection();
        SavedLanguage := GlobalLanguage();
        GlobalLanguage(1033);
        AssertKeyNotAValue('{}', 'entryNos needs a target');
        AssertKeyNotAValue('[1]', 'entryNos needs a target');
        GlobalLanguage(1039);
        AssertKeyNotAValue('{}', 'entryNos þarf target');
        AssertKeyNotAValue('[1]', 'entryNos þarf target');
        GlobalLanguage(SavedLanguage);
        Assert.AreEqual(LastCorrectionNo, LastCorrection(), 'No correction is logged');
        Cleanup();
    end;

    /// <summary>#64: an empty list, a list without target and an item without entryNos and documentNo are still InvalidParameter.</summary>
    [Test]
    procedure Scenario_64_EmptyListAndMissingTargetStayInvalidParameter()
    begin
        Initialize();
        AssertInvalidItem(StrSubstNo(NotAListTok, 'G/L Entry', '[]'), 'selection[1].entryNos');
        AssertInvalidItem('{"entryNos":[1]}', 'selection[1].entryNos');
        AssertInvalidItem('{"target":"G/L Entry"}', 'selection[1]');
        Cleanup();
    end;

    /// <summary>#64: a user with only the Dimensions read role and the base-application read role gets the same refusal.</summary>
    [Test]
    procedure Permissions_64_ReadRoleGetsTheRefusal()
    var
        LowerPermissions: Codeunit "Library - Lower Permissions";
        Refused: JsonObject;
    begin
        Initialize();
        LowerPermissions.SetExactPermissionSet('BIFROST DIMRead ori');
        LowerPermissions.AddPermissionSet('D365 READ');
        LowerPermissions.AddPermissionSet('Dim Setup Test ori');
        Refused := InvokeSync(Enum::"Message Type ori"::"Dimensions.Correction.Preview", StrSubstNo(BodyTok, StrSubstNo(NotAListTok, 'G/L Entry', '""'), ''));
        LowerPermissions.SetOutsideO365Scope();
        Assert.AreEqual('InvalidParameterFormat', Refused.GetText('code'), 'Code: ' + Format(Refused));
        Assert.AreEqual('selection[1].entryNos', Refused.GetText('parameter'), 'Parameter: ' + Format(Refused));
        AssertNoPreview(Refused);
        Cleanup();
    end;

    // The value is refused with a target, without one and together with documentNo, by both types.
    local procedure AssertNotAList(ValueJson: Text; ReceivedText: Text; ErrorText: Text; ExpectedText: Text)
    var
        Items: List of [Text];
        Item: Text;
    begin
        Items.Add(StrSubstNo(NotAListTok, 'G/L Entry', ValueJson));
        Items.Add('{"entryNos":' + ValueJson + '}');
        Items.Add('{"target":"G/L Entry","documentNo":"' + DocumentTok + '","entryNos":' + ValueJson + '}');
        foreach Item in Items do begin
            AssertNotAListReply(InvokePreview(StrSubstNo(BodyTok, Item, '')), ReceivedText, ErrorText, ExpectedText);
            AssertNotAListReply(InvokeRun(StrSubstNo(BodyTok, Item, '')), ReceivedText, ErrorText, ExpectedText);
        end;
    end;

    local procedure AssertNotAListReply(Reply: JsonObject; ReceivedText: Text; ErrorText: Text; ExpectedText: Text)
    begin
        Assert.AreEqual('InvalidParameterFormat', Reply.GetText('code'), 'Code: ' + Format(Reply));
        Assert.AreEqual('selection[1].entryNos', Reply.GetText('parameter'), 'Parameter: ' + Format(Reply));
        // Foundation leaves received out when the value sent is an empty string.
        if ReceivedText = '' then
            Assert.IsFalse(Reply.Contains('received'), 'No received: ' + Format(Reply))
        else
            Assert.AreEqual(ReceivedText, Reply.GetText('received'), 'Received: ' + Format(Reply));
        Assert.AreEqual(ExpectedText, Reply.GetText('expected'), 'Expected: ' + Format(Reply));
        Assert.AreEqual(ErrorText, Reply.GetText('error'), 'Error: ' + Format(Reply));
        AssertContains(Reply.GetText('nextStep'), 'entryNos');
        AssertNoPreview(Reply);
    end;

    local procedure AssertKeyNotAValue(KeyJson: Text; ErrorText: Text)
    begin
        AssertKeyReply(InvokeFind('{"target":"G/L Entry","entryNos":[' + KeyJson + ']}'), 'entryNos[1]', KeyJson, ErrorText);
        AssertKeyReply(InvokePreview(StrSubstNo(BodyTok, GLItem(KeyJson), '')), 'selection[1].entryNos[1]', KeyJson, '');
        AssertKeyReply(InvokeRun(StrSubstNo(BodyTok, GLItem(KeyJson), '')), 'selection[1].entryNos[1]', KeyJson, '');
    end;

    local procedure AssertKeyReply(Reply: JsonObject; Parameter: Text; ReceivedText: Text; ErrorText: Text)
    begin
        Assert.AreEqual('InvalidParameter', Reply.GetText('code'), 'Code: ' + Format(Reply));
        Assert.AreEqual(Parameter, Reply.GetText('parameter'), 'Parameter: ' + Format(Reply));
        Assert.AreEqual(ReceivedText, Reply.GetText('received'), 'Received: ' + Format(Reply));
        if ErrorText <> '' then
            AssertContains(Reply.GetText('error'), ErrorText);
        AssertNoPreview(Reply);
    end;

    local procedure AssertInvalidItem(Item: Text; Parameter: Text)
    var
        Reply: JsonObject;
    begin
        Reply := InvokePreview(StrSubstNo(BodyTok, Item, ''));
        Assert.AreEqual('InvalidParameter', Reply.GetText('code'), 'Code: ' + Format(Reply));
        Assert.AreEqual(Parameter, Reply.GetText('parameter'), 'Parameter: ' + Format(Reply));
        AssertNoPreview(Reply);
    end;

    local procedure AssertMalformed(KeyJson: Text; ReceivedText: Text; ExpectedText: Text)
    begin
        AssertFormatError(InvokeFind('{"target":"G/L Entry","entryNos":[' + KeyJson + ']}'), 'entryNos[1]', ReceivedText, ExpectedText);
        AssertFormatError(InvokePreview(StrSubstNo(BodyTok, GLItem(KeyJson), '')), 'selection[1].entryNos[1]', ReceivedText, ExpectedText);
        AssertFormatError(InvokeRun(StrSubstNo(BodyTok, GLItem(KeyJson), '')), 'selection[1].entryNos[1]', ReceivedText, ExpectedText);
    end;

    local procedure AssertFormatError(Reply: JsonObject; Parameter: Text; ReceivedText: Text; ExpectedText: Text)
    begin
        Assert.AreEqual('InvalidParameterFormat', Reply.GetText('code'), 'Code: ' + Format(Reply));
        Assert.AreEqual(Parameter, Reply.GetText('parameter'), 'Parameter: ' + Format(Reply));
        if ReceivedText <> '' then
            Assert.AreEqual(ReceivedText, Reply.GetText('received'), 'Received: ' + Format(Reply));
        AssertContains(Reply.GetText('error'), ExpectedText);
        Assert.AreNotEqual('', Reply.GetText('nextStep'), 'Next step: ' + Format(Reply));
        AssertNoPreview(Reply);
    end;

    local procedure AssertUnknownKey(Reply: JsonObject; Parameter: Text; KeyText: Text)
    begin
        Assert.AreEqual('Error', Reply.GetText('status'), 'Refused: ' + Format(Reply));
        Assert.AreEqual('RecordNotFound', Reply.GetText('code'), 'Code: ' + Format(Reply));
        Assert.AreEqual(Parameter, Reply.GetText('parameter'), 'Parameter: ' + Format(Reply));
        Assert.AreEqual(KeyText, Reply.GetText('received'), 'Received: ' + Format(Reply));
        AssertContains(Reply.GetText('nextStep'), 'Dimensions.Entries.Find');
        AssertNoPreview(Reply);
    end;

    local procedure AssertNoPreview(Reply: JsonObject)
    begin
        Assert.IsFalse(Reply.Contains('previewToken'), 'No previewToken: ' + Format(Reply));
        Assert.IsFalse(Reply.Contains('rows'), 'No rows: ' + Format(Reply));
        Assert.IsFalse(Reply.Contains('correctionNo'), 'No correction: ' + Format(Reply));
    end;

    local procedure AssertCollected(Reply: JsonObject; Index: Integer; ExpectedCode: Text; Parameter: Text; ReceivedText: Text)
    var
        Entry: JsonObject;
    begin
        Entry := Reply.GetArray('errors').GetObject(Index);
        Assert.AreEqual(ExpectedCode, Entry.GetText('code'), 'Code: ' + Format(Reply));
        Assert.AreEqual(Parameter, Entry.GetText('parameter'), 'Parameter: ' + Format(Reply));
        Assert.AreEqual(ReceivedText, Entry.GetText('received'), 'Received: ' + Format(Reply));
    end;

    local procedure AssertNothingWritten(EntryNo: Integer; LastCorrectionNo: Integer)
    var
        GLEntry: Record "G/L Entry";
    begin
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(ValueATok), GLEntry."Dimension Set ID", 'The existing entry is untouched');
        Assert.AreEqual(LastCorrectionNo, LastCorrection(), 'No correction is logged');
    end;

    local procedure AssertSuccess(Reply: JsonObject)
    begin
        Assert.AreEqual('Success', Reply.GetText('status'), 'Succeeded: ' + Format(Reply));
    end;

    local procedure AssertContains(Value: Text; Expected: Text)
    begin
        Assert.IsTrue(StrPos(Value, Expected) > 0, 'Expected "' + Expected + '" in: ' + Value);
    end;

    local procedure ErrorHelp(Errors: JsonArray; ErrorCode: Text): Text
    var
        Item: JsonToken;
        Serialized: Text;
    begin
        foreach Item in Errors do begin
            Item.WriteTo(Serialized);
            if StrPos(Serialized, '"' + ErrorCode + '"') > 0 then
                exit(Serialized);
        end;
    end;

    local procedure GLItem(Keys: Text): Text
    begin
        exit(StrSubstNo(ItemTok, 'G/L Entry', Keys));
    end;

    local procedure InvokeFind(Body: Text): JsonObject
    begin
        exit(Invoke(Enum::"Message Type ori"::"Dimensions.Entries.Find", Body));
    end;

    local procedure InvokePreview(Body: Text): JsonObject
    begin
        exit(Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Preview", Body));
    end;

    local procedure InvokeRun(Body: Text): JsonObject
    begin
        exit(Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", Body));
    end;

    // Sends the request with the session language, not the default language of the company.
    local procedure Invoke(MessageType: Enum "Message Type ori"; Body: Text) Reply: JsonObject
    var
        Dispatcher: Codeunit "Dispatcher ori";
        ResponseBlob: Codeunit "Temp Blob";
        Request: BigText;
        ResponseStream: InStream;
        TaskId: Guid;
        MessageId: Guid;
        ResponseType: Text[100];
        ResponseTime: Duration;
    begin
        Request.AddText(Body);
        Dispatcher.EnqueueAndProcess(MessageType, Enum::"Message Version ori"::"1.0", '', 'XDIMKTST', 'application/json', Request, TaskId, GlobalLanguage(), MessageId, ResponseBlob, ResponseType, ResponseTime, true);
        ResponseBlob.CreateInStream(ResponseStream);
        Assert.IsTrue(Reply.ReadFrom(ResponseStream), 'Structured response');
    end;

    local procedure InvokeSync(MessageType: Enum "Message Type ori"; Body: Text) Reply: JsonObject
    var
        Dispatcher: Codeunit "Dispatcher ori";
        Request: BigText;
        Response: BigText;
        ResponseType: Text[100];
        TextResponse: Text;
    begin
        Request.AddText(Body);
        Dispatcher.Execute(MessageType, Enum::"Message Version ori"::"1.0", '', 'XDIMKTST', 'application/json', Request, Response, ResponseType, true);
        Response.GetSubText(TextResponse, 1);
        Assert.IsTrue(Reply.ReadFrom(TextResponse), 'Structured response');
    end;

    local procedure Initialize()
    var
        Dimension: Record Dimension;
    begin
        Cleanup();
        if not Dimension.Get(DimensionTok) then begin
            Dimension.Init();
            Dimension.Code := CopyStr(DimensionTok, 1, MaxStrLen(Dimension.Code));
            Dimension.Insert(false);
        end;
        InsertValue(ValueATok);
        InsertValue(ValueBTok);
    end;

    local procedure Cleanup()
    var
        Dimension: Record Dimension;
        DimensionValue: Record "Dimension Value";
        GLEntry: Record "G/L Entry";
        InvoiceHeader: Record "Sales Invoice Header";
        ProductionOrder: Record "Production Order";
    begin
        GLEntry.SetFilter("Document No.", 'XDIMK*');
        GLEntry.DeleteAll(false);
        InvoiceHeader.SetFilter("No.", 'XDIMK*');
        InvoiceHeader.DeleteAll(false);
        ProductionOrder.SetFilter("No.", 'XDIMK*');
        ProductionOrder.DeleteAll(false);
        DimensionValue.SetRange("Dimension Code", DimensionTok);
        DimensionValue.DeleteAll(false);
        if Dimension.Get(DimensionTok) then
            Dimension.Delete(false);
    end;

    local procedure InsertValue(ValueCode: Text)
    var
        DimensionValue: Record "Dimension Value";
    begin
        DimensionValue.Init();
        DimensionValue."Dimension Code" := CopyStr(DimensionTok, 1, MaxStrLen(DimensionValue."Dimension Code"));
        DimensionValue.Code := CopyStr(ValueCode, 1, MaxStrLen(DimensionValue.Code));
        DimensionValue.Insert(true);
    end;

    local procedure DimensionSetFor(ValueCode: Text): Integer
    var
        DimensionValue: Record "Dimension Value";
        TempSetEntry: Record "Dimension Set Entry" temporary;
        DimensionManagement: Codeunit DimensionManagement;
    begin
        DimensionValue.Get(DimensionTok, ValueCode);
        TempSetEntry."Dimension Code" := DimensionValue."Dimension Code";
        TempSetEntry."Dimension Value Code" := DimensionValue.Code;
        TempSetEntry."Dimension Value ID" := DimensionValue."Dimension Value ID";
        TempSetEntry.Insert(false);
        exit(DimensionManagement.GetDimensionSetID(TempSetEntry));
    end;

    local procedure SeedGLEntry(): Integer
    var
        GLEntry: Record "G/L Entry";
        EntryNo: Integer;
    begin
        EntryNo := AbsentEntryNo();
        GLEntry.Init();
        GLEntry."Entry No." := EntryNo;
        GLEntry."Document No." := CopyStr(DocumentTok, 1, MaxStrLen(GLEntry."Document No."));
        GLEntry."Dimension Set ID" := DimensionSetFor(ValueATok);
        GLEntry.Insert(false);
        exit(EntryNo);
    end;

    local procedure SeedSalesInvoice()
    var
        InvoiceHeader: Record "Sales Invoice Header";
    begin
        InvoiceHeader.Init();
        InvoiceHeader."No." := CopyStr(DocumentTok, 1, MaxStrLen(InvoiceHeader."No."));
        InvoiceHeader."Dimension Set ID" := DimensionSetFor(ValueATok);
        InvoiceHeader.Insert(false);
    end;

    local procedure AbsentEntryNo(): Integer
    var
        GLEntry: Record "G/L Entry";
    begin
        if GLEntry.FindLast() then;
        exit(GLEntry."Entry No." + 1);
    end;

    local procedure LastCorrection(): Integer
    var
        Correction: Record "Dimension Correction ori";
    begin
        if Correction.FindLast() then;
        exit(Correction."Entry No.");
    end;

    local procedure DeleteCorrection(CorrectionNo: Integer)
    var
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
    begin
        CorrectionLine.SetRange("Correction No.", CorrectionNo);
        CorrectionLine.DeleteAll(false);
        if Correction.Get(CorrectionNo) then
            Correction.Delete(false);
    end;
}
