namespace Origo.Bifrost.Dimensions.Test;

using Microsoft.Finance.Analysis;
using Microsoft.Finance.Dimension;
using Microsoft.Finance.GeneralLedger.Ledger;
using Microsoft.Finance.GeneralLedger.Setup;
using Microsoft.Sales.History;
using Microsoft.Sales.Receivables;
using Origo.Bifrost;
using Origo.Bifrost.Dimensions;
using System.TestLibraries.Security.AccessControl;
using System.TestLibraries.Utilities;
using System.Security.User;

/// <summary>
/// Tests Dimensions.Correction.Run: a run after a preview, a stale token, the rollback on a mid-run error, the global and shortcut
/// dimension code fields, the analysis view update, the correction log, and the permission sets.
/// Each test seeds its own XDIMT data, then restores General Ledger Setup and deletes only the correction-log rows that run created.
/// </summary>
codeunit 98350 "Dim Corr Run Tst ori"
{
    Subtype = Test;
    TestPermissions = Disabled;
    Permissions = tabledata "Cust. Ledger Entry" = RIMD,
                  tabledata "Default Dimension" = RIMD,
                  tabledata "User Setup" = RIMD,
                  tabledata "G/L Entry" = RIMD,
                  tabledata "Sales Invoice Header" = RIMD,
                  tabledata "Sales Invoice Line" = RIMD,
                  tabledata Dimension = RIMD,
                  tabledata "Dimension Value" = RIMD,
                  tabledata "Dimension Set Entry" = RIMD,
                  tabledata "General Ledger Setup" = RIMD,
                  tabledata "Analysis View" = RIMD,
                  tabledata "Analysis View Entry" = RIMD,
                  tabledata "Dimension Correction ori" = RIMD,
                  tabledata "Dim. Correction Line ori" = RIMD;

    var
        Assert: Codeunit "Library Assert";
        DocumentTok: Label 'XDIMT-001', Locked = true;
        DimensionTok: Label 'XDIMT', Locked = true;
        OtherDimensionTok: Label 'XDIMU', Locked = true;
        ValueATok: Label 'XVA', Locked = true;
        ValueBTok: Label 'XVB', Locked = true;
        ViewTok: Label 'XDIMTAV', Locked = true;
        SavedGlobalDim1Code: Code[20];
        SavedShortcutDim1Code: Code[20];
        LedgerSetupSaved: Boolean;
        CorrectionLogFloor: Integer;
        CorrectionLogFloorSet: Boolean;

    /// <summary>AC2/AC3/AC5/AC7: a run after a preview writes the ok rows, the global and shortcut fields and the log, and skips own-dimension lines.</summary>
    [Test]
    procedure Scenario_AC03_RunAfterPreviewWritesRowsFieldsAndLog()
    var
        GLEntry: Record "G/L Entry";
        Header: Record "Sales Invoice Header";
        Line: Record "Sales Invoice Line";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        Preview: JsonObject;
        Reply: JsonObject;
        EntryNo: Integer;
        OldSetId: Integer;
        Body: Text;
    begin
        // [GIVEN] An invoice with XVA, a line with XVA, a line with its own XVB, and a G/L entry of the document with XVA; XDIMT is global dimension 1 and shortcut dimension 1
        Initialize(10);
        SeedSalesInvoice(DocumentTok, ValueATok, ValueATok, ValueBTok);
        EntryNo := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        GLEntry.Get(EntryNo);
        OldSetId := GLEntry."Dimension Set ID";
        Body := StrSubstNo('"selection":[{"documentNo":"%1"}],"changes":[{"code":"%2","action":"set","value":"%3"}],"reason":"Wrong value"', DocumentTok, DimensionTok, ValueBTok);
        // [WHEN] Previewing and then running with the token
        Preview := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Preview", '{' + Body + '}');
        Assert.AreEqual('Success', Preview.GetText('status'), Format(Preview));
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{' + Body + ',"previewToken":"' + Preview.GetText('previewToken') + '"}');
        // [THEN] Header, line 10000 and the G/L entry are corrected; line 20000 is untouched; the fields and the log agree
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(3, Reply.GetInteger('rowCount'), 'Header, one line and one ledger entry');
        Assert.AreEqual(1, Reply.GetInteger('skippedCount'), 'The own-dimensions line');
        Assert.IsTrue(Reply.GetInteger('correctionNo') > 0, 'Correction number');
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueBTok, '', ''), GLEntry."Dimension Set ID", 'G/L entry set');
        Assert.AreEqual(ValueBTok, GLEntry."Global Dimension 1 Code", 'Global dimension 1 Code');
        Header.Get(DocumentTok);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueBTok, '', ''), Header."Dimension Set ID", 'Header set');
        Assert.AreEqual(ValueBTok, Header."Shortcut Dimension 1 Code", 'Shortcut dimension 1 Code');
        Line.Get(DocumentTok, 10000);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueBTok, '', ''), Line."Dimension Set ID", 'Line 10000 set');
        Line.Get(DocumentTok, 20000);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueBTok, '', ''), Line."Dimension Set ID", 'Line 20000 keeps its own set (XVB)');
        Correction.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(Correction.Status::Completed, Correction.Status, 'Log status');
        Assert.AreEqual(3, Correction."Row Count", 'Log row count');
        Assert.AreEqual('Wrong value', Correction.Reason, 'Log reason');
        Assert.AreNotEqual('', Correction."User ID", 'Log user');
        CorrectionLine.SetRange("Correction No.", Correction."Entry No.");
        Assert.AreEqual(3, CorrectionLine.Count(), 'Log lines');
        CorrectionLine.SetRange("Table No.", 17);
        CorrectionLine.FindFirst();
        Assert.AreEqual(OldSetId, CorrectionLine."Old Dimension Set ID", 'Old set in the log');
        Assert.AreEqual(GLEntry."Dimension Set ID", CorrectionLine."New Dimension Set ID", 'New set in the log');
        Assert.AreEqual(GLEntry.SystemId, CorrectionLine."Record SystemId", 'SystemId in the log');
        Cleanup();
        AssertLedgerSetupRestored();
    end;

    /// <summary>AC2/AC7: a stale token is refused with PreconditionFailed and nothing is written or logged.</summary>
    [Test]
    procedure Scenario_AC02_StaleTokenIsRefused()
    var
        GLEntry: Record "G/L Entry";
        Preview: JsonObject;
        Reply: JsonObject;
        EntryNo: Integer;
        Body: Text;
    begin
        // [GIVEN] A preview of one G/L entry, then the entry's set changes
        Initialize(10);
        EntryNo := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        Body := StrSubstNo('"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}],"reason":"r"', EntryNo, DimensionTok, ValueBTok);
        Preview := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Preview", '{' + Body + '}');
        InsertValue(OtherDimensionTok, 'XUA', false);
        GLEntry.Get(EntryNo);
        GLEntry."Dimension Set ID" := DimensionSetFor(DimensionTok, ValueATok, OtherDimensionTok, 'XUA');
        GLEntry.Modify(false);
        // [WHEN] Running with the old token
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{' + Body + ',"previewToken":"' + Preview.GetText('previewToken') + '"}');
        // [THEN] PreconditionFailed with nextStep preview again; the entry and the log are untouched
        Assert.AreEqual('Error', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), Format(Reply));
        Assert.AreEqual('preview again', Reply.GetText('nextStep'), 'Next step');
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueATok, OtherDimensionTok, 'XUA'), GLEntry."Dimension Set ID", 'Not corrected');
        AssertNoCorrectionLogFromThisRun();
        Cleanup();
    end;

    /// <summary>AC3/AC7: an error on a later row rolls back every earlier row and names the failing row.</summary>
    [Test]
    procedure Scenario_AC03_MidRunErrorRollsBack()
    var
        GLEntry: Record "G/L Entry";
        FailSubscriber: Codeunit "Dim Corr Fail Sub ori";
        Reply: JsonObject;
        FirstNo: Integer;
        SecondNo: Integer;
        Body: Text;
    begin
        // [GIVEN] Two G/L entries and a subscriber that fails the second row
        Initialize(10);
        FirstNo := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        SecondNo := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        Commit();
        FailSubscriber.FailOnRow(2);
        BindSubscription(FailSubscriber);
        Body := StrSubstNo('"selection":[{"target":"G/L Entry","entryNos":[%1,%2]}],"changes":[{"code":"%3","action":"set","value":"%4"}],"reason":"r"', FirstNo, SecondNo, DimensionTok, ValueBTok);
        // [WHEN] Running
        asserterror Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{' + Body + '}');
        UnbindSubscription(FailSubscriber);
        // [THEN] The error names the row, neither entry changed and no log lines remain
        Assert.IsTrue(StrPos(GetLastErrorText(), 'G/L Entry') > 0, 'Names the table: ' + GetLastErrorText());
        Assert.IsTrue(StrPos(GetLastErrorText(), Format(SecondNo)) > 0, 'Names the key: ' + GetLastErrorText());
        GLEntry.Get(FirstNo);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueATok, '', ''), GLEntry."Dimension Set ID", 'First row rolled back');
        GLEntry.Get(SecondNo);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueATok, '', ''), GLEntry."Dimension Set ID", 'Second row untouched');
        AssertNoCorrectionLogFromThisRun();
        Cleanup();
        // The Commit above persisted the ledger-setup change. Commit the restore and the removal of the seeded entries.
        Commit();
        AssertLedgerSetupRestored();
    end;

    /// <summary>AC4/AC7: a correction of G/L Entry updates the analysis views that include the changed dimension.</summary>
    [Test]
    procedure Scenario_AC04_AnalysisViewIsUpdated()
    var
        AnalysisView: Record "Analysis View";
        Reply: JsonObject;
        EntryNo: Integer;
        Body: Text;
    begin
        // [GIVEN] An analysis view on XDIMT and a G/L entry with XVA
        Initialize(10);
        AnalysisView.Init();
        AnalysisView.Code := ViewTok;
        AnalysisView.Name := ViewTok;
        AnalysisView."Account Filter" := 'XNOACCOUNT';
        AnalysisView."Dimension 1 Code" := DimensionTok;
        AnalysisView.Insert(false);
        EntryNo := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        Body := StrSubstNo('"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}],"reason":"r"', EntryNo, DimensionTok, ValueBTok);
        // [WHEN] Running
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{' + Body + '}');
        // [THEN] The view is reported as updated
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(1, Reply.GetArray('analysisViews').Count(), 'Updated views: ' + Format(Reply));
        Cleanup();
    end;

    /// <summary>AC1/AC7: a request without the needed parameters, and a run where every row is refused, write nothing.</summary>
    [Test]
    procedure Scenario_AC02_InvalidAndRefusedRequestsWriteNothing()
    var
        Reply: JsonObject;
        EntryNo: Integer;
    begin
        Initialize(10);
        EntryNo := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{"changes":[]}');
        Assert.AreEqual('Error', Reply.GetText('status'), 'Missing selection: ' + Format(Reply));
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"XNOPE","action":"remove"}],"reason":"r"}', EntryNo));
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), 'All rows refused: ' + Format(Reply));
        AssertNoCorrectionLogFromThisRun();
        Cleanup();
    end;

    /// <summary>AC7: the Read set cannot run a correction; the Full set can.</summary>
    [Test]
    procedure Permissions_ReadCannotRunFullCan()
    var
        Correction: Record "Dimension Correction ori";
        LowerPermissions: Codeunit "Library - Lower Permissions";
        RunType: Interface "Msg Interface ori";
        ReadEnabled: Boolean;
        ReadCanWrite: Boolean;
        FullEnabled: Boolean;
    begin
        RunType := Enum::"Message Type ori"::"Dimensions.Correction.Run";
        LowerPermissions.SetExactPermissionSet('BIFROST DIMRead ori');
        ReadEnabled := RunType.IsEnabled();
        ReadCanWrite := Correction.WritePermission();
        LowerPermissions.SetExactPermissionSet('BIFROST DIMFull ori');
        FullEnabled := RunType.IsEnabled();
        LowerPermissions.SetOutsideO365Scope();
        Assert.IsFalse(ReadEnabled, 'Run is not enabled for the Read set');
        Assert.IsFalse(ReadCanWrite, 'The Read set cannot write the log');
        Assert.IsTrue(FullEnabled, 'Run is enabled for the Full set');
    end;

    /// <summary>AC7: help in English and Icelandic.</summary>
    [Test]
    procedure Scenario_AC07_HelpInEnglishAndIcelandic()
    var
        Impl: Codeunit "Dim Corr Run Impl ori";
        Parameters: JsonArray;
        Response: JsonObject;
        Examples: JsonArray;
        Errors: JsonArray;
        SavedLanguage: Integer;
    begin
        SavedLanguage := GlobalLanguage();
        GlobalLanguage(1033);
        Assert.IsTrue(Impl.GetParameters(Parameters), 'Parameters chapter');
        Assert.IsTrue(Impl.GetResponse(Response), 'Response chapter');
        Assert.IsTrue(Impl.GetErrors(Errors), 'Errors chapter');
        Assert.IsTrue(Impl.GetExamples(Examples), 'Examples chapter');
        Assert.IsTrue(StrPos(Impl.GetKeywords(), 'dimension correction') > 0, 'English keywords');
        Assert.IsTrue(StrPos(Impl.GetDescription(), 'Applies') > 0, 'English description');
        GlobalLanguage(1039);
        Assert.IsTrue(StrPos(Impl.GetKeywords(), 'víddaleiðrétting') > 0, 'Icelandic keywords: ' + Impl.GetKeywords());
        Assert.IsTrue(StrPos(Impl.GetDescription(), 'Framkvæmir') > 0, 'Icelandic description');
        GlobalLanguage(SavedLanguage);
    end;

    /// <summary>Issue 28 AC3: both languages declare exactly the five Run parameters.</summary>
    [Test]
    procedure Scenario_Issue28_AC03_ParametersDeclareNoMaxRows()
    var
        Impl: Codeunit "Dim Corr Run Impl ori";
        Parameters: JsonArray;
        Parameter: JsonToken;
        Names: List of [Text];
        SavedLanguage: Integer;
        LanguageId: Integer;
    begin
        SavedLanguage := GlobalLanguage();
        for LanguageId := 1033 to 1039 do
            if LanguageId in [1033, 1039] then begin
                GlobalLanguage(LanguageId);
                Clear(Parameters);
                Clear(Names);
                Assert.IsTrue(Impl.GetParameters(Parameters), 'Parameters chapter');
                Assert.AreEqual(5, Parameters.Count(), 'Exactly five Run parameters');
                foreach Parameter in Parameters do
                    Names.Add(Parameter.AsObject().GetText('name'));
                Assert.IsTrue(Names.Contains('selection'), 'selection declared');
                Assert.IsTrue(Names.Contains('allowPartial'), 'allowPartial declared');
                Assert.IsTrue(Names.Contains('changes'), 'changes declared');
                Assert.IsTrue(Names.Contains('reason'), 'reason declared');
                Assert.IsTrue(Names.Contains('previewToken'), 'previewToken declared');
                Assert.IsFalse(Names.Contains('maxRows'), 'maxRows belongs only to Preview');
            end;
        GlobalLanguage(SavedLanguage);
    end;

    /// <summary>Issue 28 AC4: Dispatcher refuses undeclared maxRows atomically; the same request without it succeeds in both languages.</summary>
    [Test]
    procedure Scenario_Issue28_AC04_RunRefusesUndeclaredMaxRows()
    var
        SavedLanguage: Integer;
        LanguageId: Integer;
    begin
        SavedLanguage := GlobalLanguage();
        for LanguageId := 1033 to 1039 do
            if LanguageId in [1033, 1039] then begin
                GlobalLanguage(LanguageId);
                AssertRunRefusesMaxRows(',"maxRows":0');
                AssertRunRefusesMaxRows(',"maxRows":"x"');
            end;
        GlobalLanguage(SavedLanguage);
    end;

    local procedure AssertRunRefusesMaxRows(ExtraParameter: Text)
    var
        GLEntry: Record "G/L Entry";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        Preview: JsonObject;
        Reply: JsonObject;
        EntryNo: Integer;
        OldSetId: Integer;
        OldGlobalDimension: Code[20];
        Body: Text;
    begin
        // [GIVEN] The same self-seeded row and valid preview for each extra parameter.
        Initialize(10);
        EntryNo := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        GLEntry.Get(EntryNo);
        OldSetId := GLEntry."Dimension Set ID";
        OldGlobalDimension := GLEntry."Global Dimension 1 Code";
        Body := StrSubstNo('"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}],"reason":"Issue 28"', EntryNo, DimensionTok, ValueBTok);
        Preview := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Preview", '{' + Body + '}');
        Assert.AreEqual('Success', Preview.GetText('status'), Format(Preview));
        // [WHEN] The real Dispatcher receives an undeclared zero or nonnumeric maxRows.
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{' + Body + ',"previewToken":"' + Preview.GetText('previewToken') + '"' + ExtraParameter + '}');
        // [THEN] It refuses before writing a row or correction log.
        Assert.AreEqual('Error', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual('UnknownParameter', Reply.GetText('code'), Format(Reply));
        Assert.AreEqual('maxRows', Reply.GetText('parameter'), Format(Reply));
        GLEntry.Get(EntryNo);
        Assert.AreEqual(OldSetId, GLEntry."Dimension Set ID", 'Refused row retains dimension set');
        Assert.AreEqual(OldGlobalDimension, GLEntry."Global Dimension 1 Code", 'Refused row retains global dimension');
        AssertNoCorrectionLogFromThisRun();
        // [WHEN] The same valid request omits maxRows.
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{' + Body + ',"previewToken":"' + Preview.GetText('previewToken') + '"}');
        // [THEN] The row, dimension fields and correction log agree.
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(1, Reply.GetInteger('rowCount'), 'One corrected row');
        Assert.AreEqual(0, Reply.GetInteger('skippedCount'), 'No skipped rows');
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueBTok, '', ''), GLEntry."Dimension Set ID", 'Written dimension set');
        Assert.AreEqual(ValueBTok, GLEntry."Global Dimension 1 Code", 'Written global dimension');
        Correction.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(Correction.Status::Completed, Correction.Status, 'Completed correction log');
        Assert.AreEqual(1, Correction."Row Count", 'Log row count');
        Assert.AreEqual('Issue 28', Correction.Reason, 'Log reason');
        CorrectionLine.SetRange("Correction No.", Correction."Entry No.");
        Assert.AreEqual(1, CorrectionLine.Count(), 'One correction line');
        CorrectionLine.FindFirst();
        Assert.AreEqual(OldSetId, CorrectionLine."Old Dimension Set ID", 'Logged old set');
        Assert.AreEqual(GLEntry."Dimension Set ID", CorrectionLine."New Dimension Set ID", 'Logged new set');
        Assert.AreEqual(GLEntry.SystemId, CorrectionLine."Record SystemId", 'Logged record');
        Cleanup();
    end;

    /// <summary>Issue 28 AC5: the Run implementation collects other errors without reading maxRows in both languages.</summary>
    [Test]
    procedure Scenario_Issue28_AC05_SharedReaderSkipsMaxRows()
    var
        TempArgument: Record "Message Argument ori" temporary;
        Impl: Codeunit "Dim Corr Run Impl ori";
        Reply: JsonObject;
        Request: JsonObject;
        SavedLanguage: Integer;
        LanguageId: Integer;
        ExtraParameter: Text;
        Variant: Integer;
    begin
        SavedLanguage := GlobalLanguage();
        for LanguageId := 1033 to 1039 do
            if LanguageId in [1033, 1039] then begin
                GlobalLanguage(LanguageId);
                for Variant := 1 to 2 do begin
                    Initialize(10);
                    if Variant = 1 then
                        ExtraParameter := ',"maxRows":0'
                    else
                        ExtraParameter := ',"maxRows":"x"';
                    Clear(TempArgument);
                    TempArgument.ID := CreateGuid();
                    TempArgument.Insert();
                    Request.ReadFrom('{"selection":[],"changes":[{"code":"XDIMT","action":"replace"}],"previewToken":5' + ExtraParameter + '}');
                    TempArgument.SetRequestJson(Request);
                    Impl.Execute(TempArgument);
                    Reply := TempArgument.GetResponseJson();
                    AssertCollected(Reply, 3);
                    AssertCollectedError(Reply, 0, 'InvalidParameter', 'selection', '[]');
                    AssertCollectedError(Reply, 1, 'InvalidParameter', 'changes[1].action', 'replace');
                    AssertCollectedError(Reply, 2, 'InvalidParameterFormat', 'previewToken', '5');
                    AssertNoCorrectionLogFromThisRun();
                    Cleanup();
                end;
            end;
        GlobalLanguage(SavedLanguage);
    end;

    /// <summary>#18: a refused Run answers every problem, including previewToken, and writes nothing.</summary>
    [Test]
    procedure Scenario_Issue18_MultipleErrorsWriteNothing()
    var
        Reply: JsonObject;
    begin
        Initialize(10);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{"selection":[],"changes":[{"code":"XDIMT","action":"replace"}],"previewToken":5}');
        AssertCollected(Reply, 3);
        AssertCollectedError(Reply, 0, 'InvalidParameter', 'selection', '[]');
        AssertCollectedError(Reply, 1, 'InvalidParameter', 'changes[1].action', 'replace');
        AssertCollectedError(Reply, 2, 'InvalidParameterFormat', 'previewToken', '5');
        AssertNoCorrectionLogFromThisRun();
        Cleanup();
    end;

    /// <summary>The merged #18/#20 validation collects an invalid allowPartial with other errors and writes nothing.</summary>
    [Test]
    procedure Scenario_Issue18_20_PartialErrorCollected()
    var
        Reply: JsonObject;
    begin
        Initialize(10);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{"allowPartial":"true","selection":[],"changes":[{"code":"XDIMT","action":"replace"}],"previewToken":5}');
        AssertCollected(Reply, 4);
        AssertCollectedError(Reply, 0, 'InvalidParameterFormat', 'allowPartial', 'true');
        AssertCollectedError(Reply, 1, 'InvalidParameter', 'selection', '[]');
        AssertCollectedError(Reply, 2, 'InvalidParameter', 'changes[1].action', 'replace');
        AssertCollectedError(Reply, 3, 'InvalidParameterFormat', 'previewToken', '5');
        AssertNoCorrectionLogFromThisRun();
        Cleanup();
    end;

    /// <summary>Issue 20 AC1: DIM-011 refuses every document in the request, with details and no correction log.</summary>
    [Test]
    procedure Scenario_Issue20_AC01_DocumentRefusalIsAtomic()
    var
        Header: Record "Sales Invoice Header";
        Line: Record "Sales Invoice Line";
        GLEntry: Record "G/L Entry";
        Reply: JsonObject;
        Detail: JsonObject;
        EntryNo: Integer;
        Body: Text;
    begin
        Initialize(100);
        SeedIssue20Document();
        EntryNo := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        SeedSalesInvoice('XDIMT-CLEAN', ValueATok, ValueATok, ValueATok);
        Body := StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]},{"documentNo":"XDIMT-CLEAN"},{"documentNo":"%2"}],"changes":[{"code":"%3","action":"set","value":"%4"}]}', EntryNo, DocumentTok, DimensionTok, ValueBTok);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", Body);
        Detail := Reply;
        Assert.AreEqual('PreconditionFailed', Detail.GetText('code'), Format(Reply));
        Assert.IsTrue(StrPos(Detail.GetText('nextStep'), 'allowPartial: true') > 0, 'Partial opt-in next step');
        Assert.IsTrue(StrPos(Format(Reply), 'Sales Invoice') > 0, 'Header identified');
        Assert.IsTrue(StrPos(Format(Reply), 'Cust. Ledger Entry') > 0, 'Customer entry identified');
        Assert.IsTrue(StrPos(Format(Reply), 'reason') > 0, 'Refusal reason identified');
        Header.Get('XDIMT-CLEAN');
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueATok, '', ''), Header."Dimension Set ID", 'Other document untouched');
        Line.Get(DocumentTok, 10000);
        Assert.AreEqual(Header."Dimension Set ID", Line."Dimension Set ID", 'Writable sibling untouched');
        GLEntry.Get(EntryNo);
        Assert.AreEqual(Header."Dimension Set ID", GLEntry."Dimension Set ID", 'Overlapping entry untouched');
        AssertNoCorrectionLogFromThisRun();
        Cleanup();
    end;

    /// <summary>Issue 20 AC2: explicit partial correction writes only ok rows and logs the same counts.</summary>
    [Test]
    procedure Scenario_Issue20_AC02_OptInWritesOkRows()
    var
        Header: Record "Sales Invoice Header";
        Line: Record "Sales Invoice Line";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        Reply: JsonObject;
    begin
        Initialize(100);
        SeedIssue20Document();
        SeedGLEntryTwo(DocumentTok, ValueATok, '');
        SeedGLEntryTwo(DocumentTok, ValueATok, '');
        SeedGLEntryTwo(DocumentTok, ValueATok, '');
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{' + Issue20Body() + ',"allowPartial":true}');
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(5, Reply.GetInteger('rowCount'), 'Two lines and three G/L entries');
        Assert.AreEqual(2, Reply.GetInteger('refusedCount'), 'Header and customer entry');
        Header.Get(DocumentTok);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueATok, '', ''), Header."Dimension Set ID", 'Refused header unchanged');
        Line.Get(DocumentTok, 10000);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueBTok, '', ''), Line."Dimension Set ID", 'Ok line written');
        Correction.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(Correction.Status::Completed, Correction.Status, 'Completed log');
        CorrectionLine.SetRange("Correction No.", Correction."Entry No.");
        Assert.AreEqual(5, CorrectionLine.Count(), 'Only written rows logged');
        Cleanup();
    end;

    /// <summary>Issue 20 AC4: entryNos header cascades retain per-row behaviour without a document verdict.</summary>
    [Test]
    procedure Scenario_Issue20_AC04_EntrySelectionStaysPartial()
    var
        Reply: JsonObject;
    begin
        Initialize(100);
        SeedIssue20Document();
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", StrSubstNo('{"selection":[{"target":"Sales Invoice","entryNos":["%1"]}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', DocumentTok, DimensionTok, ValueBTok));
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(2, Reply.GetInteger('rowCount'), 'Lines written');
        Assert.AreEqual(1, Reply.GetInteger('refusedCount'), 'Header refused');
        Cleanup();
    end;

    /// <summary>Issue 20 AC5: reject every JSON type except boolean before writing or logging.</summary>
    [Test]
    procedure Scenario_Issue20_AC05_InvalidPartialTypes()
    var
        InvalidValues: JsonArray;
        Value: JsonToken;
        Serialized: Text;
        Reply: JsonObject;
    begin
        Initialize(100);
        InvalidValues.ReadFrom('["true",1,null,{},[]]');
        foreach Value in InvalidValues do begin
            Value.WriteTo(Serialized);
            Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{' + Issue20Body() + ',"allowPartial":' + Serialized + '}');
            Assert.AreEqual('InvalidParameterFormat', Reply.GetText('code'), Format(Reply));
        end;
        AssertNoCorrectionLogFromThisRun();
        Cleanup();
    end;

    /// <summary>Issue 20 AC3: a token cannot be reused with the opposite allowPartial setting.</summary>
    [Test]
    procedure Scenario_Issue20_AC03_ChangedPolicyTokenRefused()
    var
        Preview: JsonObject;
        Reply: JsonObject;
    begin
        Initialize(100);
        SeedSalesInvoice(DocumentTok, ValueATok, ValueATok, ValueATok);
        Preview := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Preview", '{' + Issue20Body() + '}');
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{' + Issue20Body() + ',"allowPartial":true,"previewToken":"' + Preview.GetText('previewToken') + '"}');
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), Format(Reply));
        Preview := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Preview", '{' + Issue20Body() + ',"allowPartial":true}');
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{' + Issue20Body() + ',"previewToken":"' + Preview.GetText('previewToken') + '"}');
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), Format(Reply));
        AssertNoCorrectionLogFromThisRun();
        Cleanup();
    end;

    local procedure SeedIssue20Document()
    var
        Header: Record "Sales Invoice Header";
        CustEntry: Record "Cust. Ledger Entry";
        DefaultDimension: Record "Default Dimension";
    begin
        SeedSalesInvoice(DocumentTok, ValueATok, ValueATok, ValueATok);
        Header.Get(DocumentTok);
        Header."Sell-to Customer No." := 'XDIMT-C';
        Header.Modify(false);
        CustEntry.Init();
        if CustEntry.FindLast() then
            CustEntry."Entry No." += 1
        else
            CustEntry."Entry No." := 1;
        CustEntry."Customer No." := 'XDIMT-C';
        CustEntry."Document No." := DocumentTok;
        CustEntry."Posting Date" := 20260115D;
        CustEntry."Dimension Set ID" := DimensionSetFor(DimensionTok, ValueATok, '', '');
        CustEntry.Insert(false);
        DefaultDimension.Init();
        DefaultDimension."Table ID" := 18;
        DefaultDimension."No." := 'XDIMT-C';
        DefaultDimension."Dimension Code" := DimensionTok;
        DefaultDimension."Dimension Value Code" := ValueATok;
        DefaultDimension."Value Posting" := DefaultDimension."Value Posting"::"Same Code";
        DefaultDimension.Insert(false);
    end;

    local procedure Issue20Body(): Text
    begin
        exit(StrSubstNo('"selection":[{"documentNo":"%1"}],"changes":[{"code":"%2","action":"set","value":"%3"}]', DocumentTok, DimensionTok, ValueBTok));
    end;

    /// <summary>#21 AC1: closing the period after Preview prevents Run from writing the row or a correction log.</summary>
    [Test]
    procedure Scenario_21_AC01_ClosedPeriodRunWritesNothing()
    var
        SavedGL: Record "General Ledger Setup";
        SavedUser: Record "User Setup";
        GLEntry: Record "G/L Entry";
        HadUser: Boolean;
        EntryNo: Integer;
        OldSetId: Integer;
        Reply: JsonObject;
        Body: Text;
    begin
        Initialize(10);
        SavePeriod(SavedGL, SavedUser, HadUser);
        SetPeriod(0D, 0D, true);
        SetPeriod(0D, 0D, false);
        EntryNo := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        GLEntry.Get(EntryNo);
        OldSetId := GLEntry."Dimension Set ID";
        Body := StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}],"reason":"Xperiod test"}', EntryNo, DimensionTok, ValueBTok);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Preview", Body);
        Assert.AreEqual('ok', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Open preview');
        SetPeriod(20260116D, 0D, false);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", Body);
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), 'Run recomputes period check');
        GLEntry.Get(EntryNo);
        Assert.AreEqual(OldSetId, GLEntry."Dimension Set ID", 'No business write');
        AssertNoCorrectionLogFromThisRun();
        RestorePeriod(SavedGL, SavedUser, HadUser);
        Cleanup();
    end;

    local procedure SavePeriod(var SavedGL: Record "General Ledger Setup"; var SavedUser: Record "User Setup"; var HadUser: Boolean)
    begin
        SavedGL.Get();
        HadUser := SavedUser.Get(UserId());
    end;

    local procedure SetPeriod(FromDate: Date; ToDate: Date; UserRange: Boolean)
    var
        GLSetup: Record "General Ledger Setup";
        UserSetup: Record "User Setup";
    begin
        if UserRange then begin
            if not UserSetup.Get(UserId()) then begin
                UserSetup.Init();
                UserSetup."User ID" := CopyStr(UserId(), 1, MaxStrLen(UserSetup."User ID"));
                UserSetup.Insert(false);
            end;
            UserSetup."Allow Posting From" := FromDate;
            UserSetup."Allow Posting To" := ToDate;
            UserSetup.Modify(false);
        end else begin
            GLSetup.Get();
            GLSetup."Allow Posting From" := FromDate;
            GLSetup."Allow Posting To" := ToDate;
            GLSetup.Modify(false);
        end;
    end;

    local procedure RestorePeriod(SavedGL: Record "General Ledger Setup"; SavedUser: Record "User Setup"; HadUser: Boolean)
    var
        UserSetup: Record "User Setup";
    begin
        SetPeriod(SavedGL."Allow Posting From", SavedGL."Allow Posting To", false);
        if HadUser then
            SetPeriod(SavedUser."Allow Posting From", SavedUser."Allow Posting To", true)
        else
            if UserSetup.Get(UserId()) then
                UserSetup.Delete(false);
    end;

    local procedure Initialize(Threshold: Integer)
    var
        Dimension: Record Dimension;
        DimensionValue: Record "Dimension Value";
        GeneralLedgerSetup: Record "General Ledger Setup";
        Correction: Record "Dimension Correction ori";
    begin
        if not CorrectionLogFloorSet then begin
            Correction.Reset();
            if Correction.FindLast() then
                CorrectionLogFloor := Correction."Entry No."
            else
                CorrectionLogFloor := 0;
            CorrectionLogFloorSet := true;
        end;
        if not LedgerSetupSaved then begin
            GeneralLedgerSetup.Get();
            SavedGlobalDim1Code := GeneralLedgerSetup."Global Dimension 1 Code";
            SavedShortcutDim1Code := GeneralLedgerSetup."Shortcut Dimension 1 Code";
            LedgerSetupSaved := true;
        end;
        Cleanup();
        SetSetup(Threshold);
        InsertDimension(DimensionTok);
        InsertDimension(OtherDimensionTok);
        InsertValue(DimensionTok, ValueATok, false);
        InsertValue(DimensionTok, ValueBTok, false);
        Dimension.Get(DimensionTok);
        Dimension.Blocked := false;
        Dimension.Modify();
        DimensionValue.Get(DimensionTok, ValueBTok);
        DimensionValue.Blocked := false;
        DimensionValue.Modify();
        GeneralLedgerSetup.Get();
        GeneralLedgerSetup."Global Dimension 1 Code" := DimensionTok;
        GeneralLedgerSetup."Shortcut Dimension 1 Code" := DimensionTok;
        GeneralLedgerSetup.Modify(false);
    end;

    local procedure Cleanup()
    var
        CustEntry: Record "Cust. Ledger Entry";
        DefaultDimension: Record "Default Dimension";
        GLEntry: Record "G/L Entry";
        InvoiceHeader: Record "Sales Invoice Header";
        InvoiceLine: Record "Sales Invoice Line";
        AnalysisView: Record "Analysis View";
        AnalysisViewEntry: Record "Analysis View Entry";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        GeneralLedgerSetup: Record "General Ledger Setup";
    begin
        CustEntry.SetFilter("Document No.", 'XDIMT*');
        CustEntry.DeleteAll(false);
        DefaultDimension.SetRange("Table ID", 18);
        DefaultDimension.SetRange("No.", 'XDIMT-C');
        DefaultDimension.DeleteAll(false);
        GLEntry.SetFilter("Document No.", 'XDIMT*');
        GLEntry.DeleteAll(false);
        InvoiceHeader.SetFilter("No.", 'XDIMT*');
        InvoiceHeader.DeleteAll(false);
        InvoiceLine.SetFilter("Document No.", 'XDIMT*');
        InvoiceLine.DeleteAll(false);
        AnalysisViewEntry.SetRange("Analysis View Code", ViewTok);
        AnalysisViewEntry.DeleteAll(false);
        if AnalysisView.Get(ViewTok) then
            AnalysisView.Delete(false);
        if CorrectionLogFloorSet then begin
            CorrectionLine.SetFilter("Correction No.", '>%1', CorrectionLogFloor);
            CorrectionLine.DeleteAll(false);
            Correction.SetFilter("Entry No.", '>%1', CorrectionLogFloor);
            Correction.DeleteAll(false);
        end;
        if LedgerSetupSaved then begin
            GeneralLedgerSetup.Get();
            GeneralLedgerSetup."Global Dimension 1 Code" := SavedGlobalDim1Code;
            GeneralLedgerSetup."Shortcut Dimension 1 Code" := SavedShortcutDim1Code;
            GeneralLedgerSetup.Modify(false);
        end;
    end;

    local procedure AssertNoCorrectionLogFromThisRun()
    var
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
    begin
        Correction.SetFilter("Entry No.", '>%1', CorrectionLogFloor);
        Assert.AreEqual(0, Correction.Count(), 'No log entry from this run');
        CorrectionLine.SetFilter("Correction No.", '>%1', CorrectionLogFloor);
        Assert.AreEqual(0, CorrectionLine.Count(), 'No log lines from this run');
    end;

    local procedure AssertLedgerSetupRestored()
    var
        GeneralLedgerSetup: Record "General Ledger Setup";
    begin
        GeneralLedgerSetup.Get();
        Assert.AreEqual(SavedGlobalDim1Code, GeneralLedgerSetup."Global Dimension 1 Code", 'Global dimension 1 restored');
        Assert.AreEqual(SavedShortcutDim1Code, GeneralLedgerSetup."Shortcut Dimension 1 Code", 'Shortcut dimension 1 restored');
    end;

    local procedure SetSetup(Threshold: Integer)
    var
        Dispatcher: Codeunit "Dispatcher ori";
        Request: BigText;
        Response: BigText;
        Reply: JsonObject;
        ResponseType: Text[100];
        TextResponse: Text;
    begin
        Request.AddText(StrSubstNo('{"requireReason":false,"backgroundThreshold":%1,"blockedDimensions":[]}', Threshold));
        Dispatcher.Execute(Enum::"Message Type ori"::"Dimensions.Setup.Set", Enum::"Message Version ori"::"1.0", '', 'XDIMTST', 'application/json', Request, Response, ResponseType, true);
        Response.GetSubText(TextResponse, 1);
        Reply.ReadFrom(TextResponse);
        Assert.AreEqual('Success', Reply.GetText('status'), 'Setup set: ' + TextResponse);
    end;

    local procedure Invoke(MessageType: Enum "Message Type ori"; Body: Text) Reply: JsonObject
    var
        Dispatcher: Codeunit "Dispatcher ori";
        Request: BigText;
        Response: BigText;
        ResponseType: Text[100];
        TextResponse: Text;
    begin
        Request.AddText(Body);
        Dispatcher.Execute(MessageType, Enum::"Message Version ori"::"1.0", '', 'XDIMTST', 'application/json', Request, Response, ResponseType, true);
        Response.GetSubText(TextResponse, 1);
        Assert.IsTrue(Reply.ReadFrom(TextResponse), 'Structured dispatch response');
    end;

    local procedure InsertDimension(DimensionCode: Text)
    var
        Dimension: Record Dimension;
    begin
        if Dimension.Get(DimensionCode) then
            exit;
        Dimension.Init();
        Dimension.Code := CopyStr(DimensionCode, 1, MaxStrLen(Dimension.Code));
        Dimension.Name := Dimension.Code;
        Dimension.Insert(false);
    end;


    local procedure InsertValue(DimensionCode: Text; ValueCode: Text; Heading: Boolean)
    var
        DimensionValue: Record "Dimension Value";
    begin
        if DimensionValue.Get(DimensionCode, ValueCode) then
            exit;
        DimensionValue.Init();
        DimensionValue."Dimension Code" := CopyStr(DimensionCode, 1, MaxStrLen(DimensionValue."Dimension Code"));
        DimensionValue.Code := CopyStr(ValueCode, 1, MaxStrLen(DimensionValue.Code));
        if Heading then
            DimensionValue."Dimension Value Type" := DimensionValue."Dimension Value Type"::Heading;
        DimensionValue.Insert(true);
    end;


    local procedure DimensionSetFor(CodeOne: Text; ValueOne: Text; CodeTwo: Text; ValueTwo: Text): Integer
    var
        TempSetEntry: Record "Dimension Set Entry" temporary;
        DimensionManagement: Codeunit DimensionManagement;
    begin
        AddSetEntry(TempSetEntry, CodeOne, ValueOne);
        AddSetEntry(TempSetEntry, CodeTwo, ValueTwo);
        if TempSetEntry.IsEmpty() then
            exit(0);
        exit(DimensionManagement.GetDimensionSetID(TempSetEntry));
    end;


    local procedure AddSetEntry(var TempSetEntry: Record "Dimension Set Entry" temporary; DimensionCode: Text; ValueCode: Text)
    var
        DimensionValue: Record "Dimension Value";
    begin
        if (DimensionCode = '') or (ValueCode = '') then
            exit;
        DimensionValue.Get(DimensionCode, ValueCode);
        TempSetEntry.Init();
        TempSetEntry."Dimension Code" := DimensionValue."Dimension Code";
        TempSetEntry."Dimension Value Code" := DimensionValue.Code;
        TempSetEntry."Dimension Value ID" := DimensionValue."Dimension Value ID";
        TempSetEntry.Insert();
    end;


    local procedure SeedGLEntryTwo(DocumentNo: Text; ValueCode: Text; OtherValueCode: Text): Integer
    var
        GLEntry: Record "G/L Entry";
    begin
        GLEntry.Init();
        if GLEntry.FindLast() then
            GLEntry."Entry No." += 1
        else
            GLEntry."Entry No." := 1;
        GLEntry."Document No." := CopyStr(DocumentNo, 1, MaxStrLen(GLEntry."Document No."));
        GLEntry."Posting Date" := 20260115D;
        GLEntry.Description := 'Dimensions preview test';
        GLEntry."Dimension Set ID" := DimensionSetFor(DimensionTok, ValueCode, OtherDimensionTok, OtherValueCode);
        GLEntry.Insert(false);
        exit(GLEntry."Entry No.");
    end;


    local procedure SeedSalesInvoice(DocumentNo: Text; HeaderValue: Text; LineOneValue: Text; LineTwoValue: Text)
    var
        Header: Record "Sales Invoice Header";
        Line: Record "Sales Invoice Line";
    begin
        Header.Init();
        Header."No." := CopyStr(DocumentNo, 1, MaxStrLen(Header."No."));
        Header."Posting Date" := 20260115D;
        Header."Dimension Set ID" := DimensionSetFor(DimensionTok, HeaderValue, '', '');
        Header.Insert(false);
        Line.Init();
        Line."Document No." := Header."No.";
        Line."Line No." := 10000;
        Line."Dimension Set ID" := DimensionSetFor(DimensionTok, LineOneValue, '', '');
        Line.Insert(false);
        Line."Line No." := 20000;
        Line."Dimension Set ID" := DimensionSetFor(DimensionTok, LineTwoValue, '', '');
        Line.Insert(false);
    end;

    local procedure AssertCollected(Reply: JsonObject; ExpectedCount: Integer)
    begin
        Assert.AreEqual('Error', Reply.GetText('status'), 'Refusal: ' + Format(Reply));
        Assert.AreEqual('MultipleErrors', Reply.GetText('code'), 'Top-level code: ' + Format(Reply));
        Assert.AreEqual(ExpectedCount, Reply.GetArray('errors').Count(), 'Every problem is reported: ' + Format(Reply));
    end;

    local procedure AssertCollectedError(Reply: JsonObject; Index: Integer; ExpectedCode: Text; ExpectedParameter: Text; ExpectedReceived: Text)
    var
        Entry: JsonObject;
    begin
        Entry := Reply.GetArray('errors').GetObject(Index);
        Assert.AreEqual(ExpectedCode, Entry.GetText('code'), 'Code of error ' + Format(Index) + ': ' + Format(Reply));
        Assert.AreEqual(ExpectedParameter, Entry.GetText('parameter'), 'Parameter of error ' + Format(Index) + ': ' + Format(Reply));
        if ExpectedReceived = '' then
            Assert.IsFalse(Entry.Contains('received'), 'No received value for error ' + Format(Index) + ': ' + Format(Reply))
        else
            Assert.AreEqual(ExpectedReceived, Entry.GetText('received'), 'Received of error ' + Format(Index) + ': ' + Format(Reply));
    end;
}
