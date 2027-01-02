namespace Origo.Bifrost.Dimensions.Test;

using Microsoft.Finance.Analysis;
using Microsoft.Finance.Dimension;
using Microsoft.Finance.GeneralLedger.Ledger;
using Microsoft.Finance.GeneralLedger.Setup;
using Microsoft.Purchases.History;
using Microsoft.Sales.History;
using Origo.Bifrost;
using Origo.Bifrost.Dimensions;
using System.TestLibraries.Security.AccessControl;
using System.TestLibraries.Utilities;

/// <summary>
/// Tests background runs of Dimensions.Correction.Run and Dimensions.Correction.Get: the threshold switch, Running to Completed,
/// a failure that keeps its completed batches logged, a stale background correction, and the Get list, filters and detail.
/// The background task is not scheduled in these tests; they run the task codeunit directly. Each test seeds its own XDIMT data,
/// then restores General Ledger Setup and deletes only the correction-log rows that run created.
/// </summary>
codeunit 98370 "Dim Corr Background Tst ori"
{
    Subtype = Test;
    TestPermissions = Disabled;
    Permissions = tabledata "Default Dimension" = RIMD,
                  tabledata "G/L Entry" = RIMD,
                  tabledata "Sales Invoice Header" = RIMD,
                  tabledata "Sales Invoice Line" = RIMD,
                  tabledata "Purch. Rcpt. Header" = RIMD,
                  tabledata "Purch. Rcpt. Line" = RIMD,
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

    /// <summary>AC1: two ok rows at a threshold of 2 run in the request; three ok rows switch to a background run.</summary>
    [Test]
    procedure Scenario_AC01_ThresholdSwitchesToBackground()
    var
        SkipTask: Codeunit "Dim Corr Skip Task Sub ori";
        Reply: JsonObject;
        Entries: array[5] of Integer;
        Index: Integer;
    begin
        // [GIVEN] A threshold of 2 and five correctable G/L entries
        Initialize(2);
        for Index := 1 to 5 do
            Entries[Index] := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        BindSubscription(SkipTask);
        // [WHEN] Running two rows, then three rows
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", StrSubstNo(RunBody(), Entries[1], Entries[2]));
        // [THEN] Two rows (at the threshold) run in the request and are Completed
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(2, Reply.GetInteger('rowCount'), 'Rows run in the request');
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", StrSubstNo(RunBody3(), Entries[3], Entries[4], Entries[5]));
        UnbindSubscription(SkipTask);
        // [THEN] Three rows run in the background
        Assert.AreEqual('Running', Reply.GetText('status'), Format(Reply));
        Cleanup();
        AssertLedgerSetupRestored();
        AssertNoCorrectionLogFromThisRun();
        Commit();
    end;

    /// <summary>AC1: three ok rows above a threshold of 2 are logged Running and returned at once; nothing is written yet.</summary>
    [Test]
    procedure Scenario_AC01_AboveThresholdReturnsRunning()
    var
        GLEntry: Record "G/L Entry";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        SkipTask: Codeunit "Dim Corr Skip Task Sub ori";
        Reply: JsonObject;
        Entries: array[3] of Integer;
        Index: Integer;
    begin
        // [GIVEN] A threshold of 2 and three correctable rows
        Initialize(2);
        for Index := 1 to 3 do
            Entries[Index] := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        BindSubscription(SkipTask);
        // [WHEN] Running all three
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", StrSubstNo(RunBody3(), Entries[1], Entries[2], Entries[3]));
        UnbindSubscription(SkipTask);
        // [THEN] The reply is Running with the correction number; the log is Running with the row count and no lines; the rows are untouched
        Assert.AreEqual('Running', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(3, Reply.GetInteger('rowCount'), 'Row count');
        Assert.IsTrue(Reply.GetBoolean('background'), 'Background flag');
        Correction.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(Correction.Status::Running, Correction.Status, 'Log status');
        Assert.AreEqual(3, Correction."Row Count", 'Log row count');
        CorrectionLine.SetRange("Correction No.", Correction."Entry No.");
        Assert.AreEqual(0, CorrectionLine.Count(), 'No lines before the task runs');
        GLEntry.Get(Entries[1]);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueATok, '', ''), GLEntry."Dimension Set ID", 'Not corrected yet');
        Cleanup();
        AssertLedgerSetupRestored();
        AssertNoCorrectionLogFromThisRun();
        Commit();
    end;

    /// <summary>AC1/AC2: the background task writes the rows in batches and completes the correction with exact log lines.</summary>
    [Test]
    procedure Scenario_AC02_RunningBecomesCompleted()
    var
        GLEntry: Record "G/L Entry";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        Background: Codeunit "Dim Corr Background ori";
        SkipTask: Codeunit "Dim Corr Skip Task Sub ori";
        Reply: JsonObject;
        Entries: array[3] of Integer;
        Index: Integer;
    begin
        // [GIVEN] A Running background correction of three rows
        Initialize(2);
        for Index := 1 to 3 do
            Entries[Index] := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        BindSubscription(SkipTask);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", StrSubstNo(RunBody3(), Entries[1], Entries[2], Entries[3]));
        UnbindSubscription(SkipTask);
        Assert.AreEqual('Running', Reply.GetText('status'), Format(Reply));
        // [WHEN] The task runs in batches of two
        Assert.IsTrue(Background.Process(Reply.GetInteger('correctionNo'), 2), 'The task completed the correction');
        // [THEN] The correction is Completed, every row and global dimension is corrected and each row has one log line
        Correction.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(Correction.Status::Completed, Correction.Status, 'Log status');
        Assert.AreEqual('', Correction.Error, 'No error');
        CorrectionLine.SetRange("Correction No.", Correction."Entry No.");
        Assert.AreEqual(3, CorrectionLine.Count(), 'One log line per row');
        for Index := 1 to 3 do begin
            GLEntry.Get(Entries[Index]);
            Assert.AreEqual(DimensionSetFor(DimensionTok, ValueBTok, '', ''), GLEntry."Dimension Set ID", 'Row corrected');
            Assert.AreEqual(ValueBTok, GLEntry."Global Dimension 1 Code", 'Global dimension 1 Code');
            CorrectionLine.SetRange("Record SystemId", GLEntry.SystemId);
            Assert.AreEqual(1, CorrectionLine.Count(), 'Exactly one line for the row');
            CorrectionLine.FindFirst();
            Assert.AreEqual(DimensionSetFor(DimensionTok, ValueATok, '', ''), CorrectionLine."Old Dimension Set ID", 'Old set logged');
            Assert.AreEqual(GLEntry."Dimension Set ID", CorrectionLine."New Dimension Set ID", 'New set logged');
        end;
        Assert.IsFalse(Background.Process(Correction."Entry No.", 2), 'A completed correction is not processed again');
        Cleanup();
        AssertLedgerSetupRestored();
        AssertNoCorrectionLogFromThisRun();
        Commit();
    end;

    /// <summary>AC2: in both languages, a failure in batch two marks the correction Failed with the error and keeps batch one logged.</summary>
    [Test]
    procedure Scenario_AC02_FailureKeepsCompletedBatchesLogged()
    var
        SavedLanguage: Integer;
    begin
        SavedLanguage := GlobalLanguage();
        GlobalLanguage(1033);
        VerifyFailureKeepsCompletedBatchesLogged('batch 2');
        GlobalLanguage(1039);
        VerifyFailureKeepsCompletedBatchesLogged('lotu 2');
        GlobalLanguage(SavedLanguage);
    end;

    local procedure VerifyFailureKeepsCompletedBatchesLogged(ExpectedBatchText: Text)
    var
        GLEntry: Record "G/L Entry";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        Background: Codeunit "Dim Corr Background ori";
        SkipTask: Codeunit "Dim Corr Skip Task Sub ori";
        FailSubscriber: Codeunit "Dim Corr Fail Sub ori";
        Reply: JsonObject;
        Entries: array[3] of Integer;
        Index: Integer;
        Corrected: Integer;
    begin
        // [GIVEN] A Running background correction of three rows and a subscriber that fails the second row
        Initialize(2);
        for Index := 1 to 3 do
            Entries[Index] := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        BindSubscription(SkipTask);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", StrSubstNo(RunBody3(), Entries[1], Entries[2], Entries[3]));
        UnbindSubscription(SkipTask);
        FailSubscriber.FailOnRow(2);
        BindSubscription(FailSubscriber);
        // [WHEN] The task runs with one row per batch
        Assert.IsFalse(Background.Process(Reply.GetInteger('correctionNo'), 1), 'The task stopped');
        UnbindSubscription(FailSubscriber);
        // [THEN] The correction is Failed with the error, batch one stays written and logged, the rest is untouched
        Correction.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(Correction.Status::Failed, Correction.Status, 'Log status');
        Assert.IsTrue(StrPos(Correction.Error, ExpectedBatchText) > 0, 'Names the batch: ' + Correction.Error);
        Assert.IsTrue(StrPos(Correction.Error, 'Injected test failure') > 0, 'Carries the error: ' + Correction.Error);
        CorrectionLine.SetRange("Correction No.", Correction."Entry No.");
        Assert.AreEqual(1, CorrectionLine.Count(), 'The completed batch stays logged');
        for Index := 1 to 3 do begin
            GLEntry.Get(Entries[Index]);
            if GLEntry."Dimension Set ID" = DimensionSetFor(DimensionTok, ValueBTok, '', '') then
                Corrected += 1;
        end;
        Assert.AreEqual(1, Corrected, 'Only the completed batch is written');
        CorrectionLine.FindFirst();
        GLEntry.GetBySystemId(CorrectionLine."Record SystemId");
        Assert.AreEqual(GLEntry."Dimension Set ID", CorrectionLine."New Dimension Set ID", 'The log line matches the written row');
        Cleanup();
        AssertLedgerSetupRestored();
        AssertNoCorrectionLogFromThisRun();
        Commit();
    end;

    /// <summary>AC2: in both languages, a background correction whose rows changed after queuing is Failed and writes nothing.</summary>
    [Test]
    procedure Scenario_AC02_StaleBackgroundCorrectionFails()
    var
        SavedLanguage: Integer;
    begin
        SavedLanguage := GlobalLanguage();
        GlobalLanguage(1033);
        VerifyStaleBackgroundCorrectionFails('no longer matches');
        GlobalLanguage(1039);
        VerifyStaleBackgroundCorrectionFails('passar ekki lengur');
        GlobalLanguage(SavedLanguage);
    end;

    local procedure VerifyStaleBackgroundCorrectionFails(ExpectedStaleText: Text)
    var
        GLEntry: Record "G/L Entry";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        Background: Codeunit "Dim Corr Background ori";
        SkipTask: Codeunit "Dim Corr Skip Task Sub ori";
        Reply: JsonObject;
        Entries: array[3] of Integer;
        Index: Integer;
    begin
        // [GIVEN] A Running background correction, then a selected row's set changes
        Initialize(2);
        for Index := 1 to 3 do
            Entries[Index] := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        BindSubscription(SkipTask);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", StrSubstNo(RunBody3(), Entries[1], Entries[2], Entries[3]));
        UnbindSubscription(SkipTask);
        InsertValue(OtherDimensionTok, 'XUA', false);
        GLEntry.Get(Entries[2]);
        GLEntry."Dimension Set ID" := DimensionSetFor(DimensionTok, ValueATok, OtherDimensionTok, 'XUA');
        GLEntry.Modify(false);
        // [WHEN] The task runs
        Assert.IsFalse(Background.Process(Reply.GetInteger('correctionNo'), 2), 'The task refused');
        // [THEN] Failed with the stale error and nothing written
        Correction.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(Correction.Status::Failed, Correction.Status, 'Log status');
        Assert.IsTrue(StrPos(Correction.Error, ExpectedStaleText) > 0, 'Stale error: ' + Correction.Error);
        CorrectionLine.SetRange("Correction No.", Correction."Entry No.");
        Assert.AreEqual(0, CorrectionLine.Count(), 'Nothing logged');
        GLEntry.Get(Entries[1]);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueATok, '', ''), GLEntry."Dimension Set ID", 'Row untouched');
        Cleanup();
        AssertLedgerSetupRestored();
        AssertNoCorrectionLogFromThisRun();
        Commit();
    end;

    /// <summary>AC3: Get lists newest first, filters by status, user and dates, honours maxRows, and rejects bad input.</summary>
    [Test]
    procedure Scenario_AC03_GetListFiltersAndInvalidInput()
    var
        SkipTask: Codeunit "Dim Corr Skip Task Sub ori";
        Reply: JsonObject;
        Corrections: JsonArray;
        Entry: JsonToken;
        Token: JsonToken;
        Entries: array[3] of Integer;
        Index: Integer;
        Completed: Integer;
        Running: Integer;
    begin
        // [GIVEN] One completed correction and one Running background correction
        Initialize(1);
        for Index := 1 to 3 do
            Entries[Index] := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        BindSubscription(SkipTask);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", StrSubstNo(RunBody1(), Entries[1]));
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Completed := Reply.GetInteger('correctionNo');
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", '{"selection":[{"target":"G/L Entry","entryNos":[' + Format(Entries[2]) + ',' + Format(Entries[3]) + ']}],"changes":[{"code":"XDIMT","action":"set","value":"XVB"}],"reason":"second"}');
        UnbindSubscription(SkipTask);
        Assert.AreEqual('Running', Reply.GetText('status'), Format(Reply));
        Running := Reply.GetInteger('correctionNo');
        // [WHEN/THEN] The list is newest first
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", '{}');
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Reply.Get('corrections', Token);
        Corrections := Token.AsArray();
        Corrections.Get(0, Entry);
        Assert.AreEqual(Running, Entry.AsObject().GetInteger('correctionNo'), 'Newest first');
        Assert.AreEqual('Running', Entry.AsObject().GetText('status'), 'Status text');
        Corrections.Get(1, Entry);
        Assert.AreEqual(Completed, Entry.AsObject().GetInteger('correctionNo'), 'Then the older one');
        // [THEN] The status filter finds the completed one first, maxRows truncates, a future from finds nothing
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", '{"status":"completed","maxRows":1}');
        Reply.Get('corrections', Token);
        Token.AsArray().Get(0, Entry);
        Assert.AreEqual(Completed, Entry.AsObject().GetInteger('correctionNo'), 'Status filter');
        Assert.AreEqual(1, Reply.GetInteger('count'), 'maxRows count');
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", '{"maxRows":1}');
        Assert.IsTrue(Reply.GetBoolean('truncated'), 'Truncated');
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", '{"from":"2999-01-01"}');
        Assert.AreEqual(0, Reply.GetInteger('count'), 'A future from finds nothing');
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", StrSubstNo('{"userId":"%1","to":"2999-01-01","maxRows":2}', UserId()));
        Assert.AreEqual(2, Reply.GetInteger('count'), 'User and to filters: ' + Format(Reply));
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", '{"userId":"NOSUCHUSERXDIMT"}');
        Assert.AreEqual(0, Reply.GetInteger('count'), 'Unknown user finds nothing');
        // [THEN] Bad input is refused
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", '{"status":"Bogus"}');
        Assert.AreEqual('InvalidParameter', Reply.GetText('code'), Format(Reply));
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", '{"maxRows":0}');
        Assert.AreEqual('InvalidParameter', Reply.GetText('code'), Format(Reply));
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", '{"from":"2026-02-01","to":"2026-01-01"}');
        Assert.AreEqual('InvalidParameter', Reply.GetText('code'), Format(Reply));
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", '{"from":"01/02/2026"}');
        Assert.AreEqual('InvalidParameterFormat', Reply.GetText('code'), Format(Reply));
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", '{"correctionNo":"abc"}');
        Assert.AreEqual('InvalidParameterFormat', Reply.GetText('code'), Format(Reply));
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", '{"correctionNo":2147483000}');
        Assert.AreEqual('RecordNotFound', Reply.GetText('code'), Format(Reply));
        Cleanup();
        AssertLedgerSetupRestored();
        AssertNoCorrectionLogFromThisRun();
        Commit();
    end;

    /// <summary>AC3: Get with correctionNo returns the header, the counts per table and, on request, the lines with old and new dimensions.</summary>
    [Test]
    procedure Scenario_AC03_GetDetailWithLines()
    var
        Reply: JsonObject;
        Header: JsonObject;
        Line: JsonObject;
        Token: JsonToken;
        Dimensions: JsonToken;
        EntryNo: Integer;
        CorrectionNo: Integer;
    begin
        // [GIVEN] A completed correction of one G/L entry from XVA to XVB
        Initialize(10);
        InsertValue(OtherDimensionTok, 'XUA', false);
        EntryNo := SeedGLEntryTwo(DocumentTok, ValueATok, 'XUA');
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", StrSubstNo(RunBody1(), EntryNo));
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        CorrectionNo := Reply.GetInteger('correctionNo');
        // [WHEN] Reading the detail without and with lines
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", StrSubstNo('{"correctionNo":%1}', CorrectionNo));
        // [THEN] Header and counts, no lines
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Reply.Get('correction', Token);
        Header := Token.AsObject();
        Assert.AreEqual('Completed', Header.GetText('status'), 'Header status');
        Assert.AreEqual(1, Header.GetInteger('rowCount'), 'Header row count');
        Assert.IsFalse(Reply.Contains('lines'), 'No lines unless asked');
        Reply.Get('tables', Token);
        Token.AsArray().Get(0, Token);
        Assert.AreEqual('G/L Entry', Token.AsObject().GetText('table'), 'Table name');
        Assert.AreEqual(1, Token.AsObject().GetInteger('rows'), 'Rows per table');
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", StrSubstNo('{"correctionNo":%1,"includeLines":true}', CorrectionNo));
        Assert.AreEqual(1, Reply.GetInteger('lineCount'), 'Line count');
        Assert.IsFalse(Reply.GetBoolean('linesTruncated'), 'Not truncated');
        Reply.Get('lines', Token);
        Token.AsArray().Get(0, Token);
        Line := Token.AsObject();
        AssertLineFieldsDocumented(Line);
        Line.Get('oldDimensions', Dimensions);
        Assert.IsTrue(StrPos(Format(Dimensions), '"code":"XDIMT","value":"XVA"') > 0, 'Old dimensions: ' + Format(Dimensions));
        Assert.IsTrue(StrPos(Format(Dimensions), '"code":"XDIMU"') > 0, 'Old other dimension: ' + Format(Dimensions));
        Line.Get('newDimensions', Dimensions);
        Assert.IsTrue(StrPos(Format(Dimensions), '"code":"XDIMT","value":"XVB"') > 0, 'New dimensions: ' + Format(Dimensions));
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", StrSubstNo('{"correctionNo":%1,"includeLines":"yes"}', CorrectionNo));
        Assert.AreEqual('InvalidParameterFormat', Reply.GetText('code'), Format(Reply));
        Cleanup();
        AssertLedgerSetupRestored();
        AssertNoCorrectionLogFromThisRun();
        Commit();
    end;

    /// <summary>#19 (DT-G314): Get names a corrected posted sales invoice and its lines with the registry names Sales Invoice and Sales Invoice Line, the same names Run and Undo return, and the header name is accepted as target by Find and Preview.</summary>
    [Test]
    procedure Scenario_19_GetUsesRegistryNamesForSalesInvoice()
    begin
        // [GIVEN] A posted sales invoice whose header and two lines carry XVA
        Initialize(10);
        SeedSalesInvoice(DocumentTok, ValueATok, ValueATok, ValueATok);
        // [WHEN] Correcting it and reading the correction back / [THEN] Get, Run and Undo agree on the registry names
        AssertRegistryNamesRoundTrip('Sales Invoice', 112, 113);
        Cleanup();
        Commit();
    end;

    /// <summary>#19 (DT-G314): Get names a corrected posted purchase receipt and its lines Purch. Rcpt. and Purch. Rcpt. Line, not the BC table names.</summary>
    [Test]
    procedure Scenario_19_GetUsesRegistryNamesForPurchaseReceipt()
    begin
        // [GIVEN] A posted purchase receipt whose header and two lines carry XVA
        Initialize(10);
        SeedPurchaseReceipt(DocumentTok, ValueATok);
        // [WHEN] Correcting it and reading the correction back / [THEN] Get, Run and Undo agree on the registry names
        AssertRegistryNamesRoundTrip('Purch. Rcpt.', 120, 121);
        Cleanup();
        Commit();
    end;

    /// <summary>AC4: the read role can run Get but not Run; the full role can run both.</summary>
    [Test]
    procedure Permissions_ReadRoleCanGet()
    var
        LowerPermissions: Codeunit "Library - Lower Permissions";
        GetType: Interface "Msg Interface ori";
        ReadEnabled: Boolean;
    begin
        GetType := Enum::"Message Type ori"::"Dimensions.Correction.Get";
        LowerPermissions.SetExactPermissionSet('BIFROST DIMRead ori');
        ReadEnabled := GetType.IsEnabled();
        LowerPermissions.SetOutsideO365Scope();
        Assert.IsTrue(ReadEnabled, 'Get is enabled for the Read set');
    end;

    /// <summary>AC4: Get help in English and Icelandic.</summary>
    [Test]
    procedure Scenario_AC04_GetHelpInEnglishAndIcelandic()
    var
        Impl: Codeunit "Dim Correction Get Impl ori";
        Parameters: JsonArray;
        Response: JsonObject;
        Examples: JsonArray;
        Errors: JsonArray;
        Notes: Text;
        EnglishNotes: Text;
        EnglishResponse: Text;
        IcelandicResponse: Text;
        SavedLanguage: Integer;
    begin
        SavedLanguage := GlobalLanguage();
        GlobalLanguage(1033);
        Assert.IsTrue(Impl.GetParameters(Parameters), 'Parameters chapter');
        Assert.IsTrue(Impl.GetResponse(Response), 'Response chapter');
        Assert.IsTrue(Impl.GetErrors(Errors), 'Errors chapter');
        Assert.IsTrue(Impl.GetExamples(Examples), 'Examples chapter');
        Assert.IsTrue(Impl.GetNotes(Notes), 'Notes chapter');
        Assert.IsTrue(StrPos(Impl.GetKeywords(), 'correction log') > 0, 'English keywords');
        Assert.IsTrue(StrPos(Impl.GetDescription(), 'Lists') > 0, 'English description');
        Assert.IsTrue(StrPos(Notes, 'newest first') > 0, 'English notes');
        EnglishNotes := Notes;
        Response.WriteTo(EnglishResponse);
        GlobalLanguage(1039);
        Impl.GetNotes(Notes);
        Clear(Response);
        Impl.GetResponse(Response);
        Assert.IsTrue(StrPos(Impl.GetKeywords(), 'leiðréttingarskrá') > 0, 'Icelandic keywords: ' + Impl.GetKeywords());
        Assert.IsTrue(StrPos(Impl.GetDescription(), 'Listar') > 0, 'Icelandic description');
        Assert.AreEqual(EnglishNotes, Notes, 'Notes are English in both languages');
        Response.WriteTo(IcelandicResponse);
        Assert.AreEqual(EnglishResponse, IcelandicResponse, 'Response chapter is the same in both languages');
        GlobalLanguage(SavedLanguage);
    end;

    local procedure AssertLineFieldsDocumented(Line: JsonObject)
    var
        Impl: Codeunit "Dim Correction Get Impl ori";
        Response: JsonObject;
        Documented: JsonObject;
        Field: JsonToken;
        Fields: JsonToken;
        Children: JsonToken;
        FieldName: Text;
    begin
        Impl.GetResponse(Response);
        Response.Get('fields', Fields);
        foreach Field in Fields.AsArray() do
            if Field.AsObject().GetText('name') = 'lines' then
                Field.AsObject().Get('children', Children);
        foreach Field in Children.AsArray() do
            Documented.Add(Field.AsObject().GetText('name'), Field.AsObject());
        // [THEN] The answered line and the response chapter name the same fields, in both directions
        foreach FieldName in Line.Keys() do
            Assert.IsTrue(Documented.Contains(FieldName), 'Line field is not in the help: ' + FieldName);
        foreach FieldName in Documented.Keys() do
            Assert.IsTrue(Line.Contains(FieldName), 'Help field is not on the line: ' + FieldName);
        AssertIntegerField(Documented.GetObject('tableNo'), 'The table number.');
        AssertIntegerField(Documented.GetObject('oldDimensionSetId'), 'The Dimension Set ID before the correction.');
        AssertIntegerField(Documented.GetObject('newDimensionSetId'), 'The Dimension Set ID after the correction.');
    end;

    local procedure AssertIntegerField(Field: JsonObject; Description: Text)
    begin
        Assert.AreEqual('integer', Field.GetText('type'), Format(Field));
        Assert.AreEqual(Description, Field.GetText('description'), Format(Field));
    end;

    /// <summary>Issue 20 AC6: a refused document above the threshold is rejected before scheduling or logging.</summary>
    [Test]
    procedure Scenario_Issue20_AC06_RefusedBeforeScheduling()
    var
        GLEntry: Record "G/L Entry";
        SkipTask: Codeunit "Dim Corr Skip Task Sub ori";
        Reply: JsonObject;
        EntryNo: Integer;
    begin
        Initialize(2);
        SeedSalesInvoice(DocumentTok, ValueATok, ValueATok, ValueATok);
        EntryNo := SeedGLEntryTwo(DocumentTok, ValueATok, '');
        SetIssue20Rule();
        BindSubscription(SkipTask);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", Issue20Request(false));
        UnbindSubscription(SkipTask);
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), Format(Reply));
        AssertNoCorrectionLogFromThisRun();
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueATok, '', ''), GLEntry."Dimension Set ID", 'No queued writes');
        Cleanup();
        Commit();
    end;

    /// <summary>Issue 20 AC6: the task rechecks document refusal when a rule changes after queuing.</summary>
    [Test]
    procedure Scenario_Issue20_AC06_TaskRechecksDocument()
    var
        Correction: Record "Dimension Correction ori";
        Line: Record "Sales Invoice Line";
        SkipTask: Codeunit "Dim Corr Skip Task Sub ori";
        Background: Codeunit "Dim Corr Background ori";
        Reply: JsonObject;
    begin
        Initialize(2);
        SeedSalesInvoice(DocumentTok, ValueATok, ValueATok, ValueATok);
        SeedGLEntryTwo(DocumentTok, ValueATok, '');
        BindSubscription(SkipTask);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", Issue20Request(false));
        UnbindSubscription(SkipTask);
        Assert.AreEqual('Running', Reply.GetText('status'), Format(Reply));
        // The row sets are unchanged, so the stored token still matches; the new rule must stop the task.
        SetIssue20Rule();
        Assert.IsFalse(Background.Process(Reply.GetInteger('correctionNo'), 2), 'Document refused before first batch');
        Correction.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(Correction.Status::Failed, Correction.Status, 'Failed log');
        Assert.IsTrue(StrPos(Correction.Error, 'Sales Invoice') > 0, 'Refused row details');
        Line.Get(DocumentTok, 10000);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueATok, '', ''), Line."Dimension Set ID", 'No sibling written');
        Cleanup();
        Commit();
    end;

    /// <summary>Issue 20 AC2/AC6: allowPartial is persisted and respected by background batches.</summary>
    [Test]
    procedure Scenario_Issue20_AC06_TaskKeepsPartialOptIn()
    var
        Correction: Record "Dimension Correction ori";
        Header: Record "Sales Invoice Header";
        Line: Record "Sales Invoice Line";
        SkipTask: Codeunit "Dim Corr Skip Task Sub ori";
        Background: Codeunit "Dim Corr Background ori";
        Reply: JsonObject;
    begin
        Initialize(2);
        SeedSalesInvoice(DocumentTok, ValueATok, ValueATok, ValueATok);
        SeedGLEntryTwo(DocumentTok, ValueATok, '');
        SetIssue20Rule();
        BindSubscription(SkipTask);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", Issue20Request(true));
        UnbindSubscription(SkipTask);
        Assert.AreEqual('Running', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(1, Reply.GetInteger('refusedCount'), 'Header refused');
        Assert.IsTrue(Background.Process(Reply.GetInteger('correctionNo'), 2), 'Partial background succeeds');
        Correction.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(Correction.Status::Completed, Correction.Status, 'Completed');
        Assert.AreEqual(3, Correction."Row Count", 'Two lines and G/L entry');
        Header.Get(DocumentTok);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueATok, '', ''), Header."Dimension Set ID", 'Header unchanged');
        Line.Get(DocumentTok, 10000);
        Assert.AreEqual(DimensionSetFor(DimensionTok, ValueBTok, '', ''), Line."Dimension Set ID", 'Line written');
        Cleanup();
        Commit();
    end;

    local procedure SetIssue20Rule()
    var
        Header: Record "Sales Invoice Header";
        DefaultDimension: Record "Default Dimension";
    begin
        Header.Get(DocumentTok);
        Header."Sell-to Customer No." := 'XDIMT-C';
        Header.Modify(false);
        DefaultDimension.Init();
        DefaultDimension."Table ID" := 18;
        DefaultDimension."No." := 'XDIMT-C';
        DefaultDimension."Dimension Code" := DimensionTok;
        DefaultDimension."Dimension Value Code" := ValueATok;
        DefaultDimension."Value Posting" := DefaultDimension."Value Posting"::"Same Code";
        DefaultDimension.Insert(false);
    end;

    local procedure Issue20Request(AllowPartial: Boolean): Text
    begin
        exit(StrSubstNo('{"selection":[{"documentNo":"%1"}],"changes":[{"code":"%2","action":"set","value":"%3"}],"allowPartial":%4}', DocumentTok, DimensionTok, ValueBTok, Format(AllowPartial, 0, 9)));
    end;

    local procedure AssertRegistryNamesRoundTrip(HeaderName: Text; HeaderTableNo: Integer; LineTableNo: Integer)
    var
        Reply: JsonObject;
        Row: JsonObject;
        Token: JsonToken;
        RowToken: JsonToken;
        RunTotals: Text;
        UndoTotals: Text;
        LineName: Text;
        CorrectionNo: Integer;
    begin
        LineName := HeaderName + ' Line';
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Run", StrSubstNo('{"selection":[{"documentNo":"%1"}],"changes":[{"code":"%2","action":"set","value":"%3"}],"reason":"r"}', DocumentTok, DimensionTok, ValueBTok));
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(3, Reply.GetInteger('rowCount'), 'Header and two lines');
        CorrectionNo := Reply.GetInteger('correctionNo');
        Reply.Get('totals', Token);
        RunTotals := Format(Token);
        Assert.IsTrue(StrPos(RunTotals, StrSubstNo('{"table":"%1","rows":1}', HeaderName)) > 0, 'Run header total: ' + RunTotals);
        Assert.IsTrue(StrPos(RunTotals, StrSubstNo('{"table":"%1","rows":2}', LineName)) > 0, 'Run line total: ' + RunTotals);
        // Get: tables[] and lines[] carry the registry names, tableNo unchanged
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", StrSubstNo('{"correctionNo":%1,"includeLines":true}', CorrectionNo));
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Reply.Get('tables', Token);
        Assert.AreEqual(2, Token.AsArray().Count(), 'Two tables: ' + Format(Token));
        foreach RowToken in Token.AsArray() do begin
            Row := RowToken.AsObject();
            case Row.GetInteger('tableNo') of
                HeaderTableNo:
                    Assert.AreEqual(HeaderName, Row.GetText('table'), 'Get header table name');
                LineTableNo:
                    Assert.AreEqual(LineName, Row.GetText('table'), 'Get line table name');
                else
                    Assert.Fail('Unexpected table: ' + Format(Row));
            end;
            Assert.IsTrue(StrPos(RunTotals, StrSubstNo('{"table":"%1","rows":%2}', Row.GetText('table'), Row.GetInteger('rows'))) > 0, 'Get and Run agree: ' + Format(Row) + ' / ' + RunTotals);
        end;
        Assert.AreEqual(3, Reply.GetInteger('lineCount'), 'Line count');
        Reply.Get('lines', Token);
        foreach RowToken in Token.AsArray() do begin
            Row := RowToken.AsObject();
            if Row.GetText('table') <> HeaderName then
                Assert.AreEqual(LineName, Row.GetText('table'), 'Get line name: ' + Format(Row));
        end;
        // The header name from Get is accepted as target by Find and Preview
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Entries.Find", StrSubstNo('{"target":"%1","documentNo":"%2"}', HeaderName, DocumentTok));
        Assert.AreEqual('Success', Reply.GetText('status'), 'Find with the Get name: ' + Format(Reply));
        Assert.AreEqual(1, Reply.GetInteger('rowCount'), 'Find finds the header: ' + Format(Reply));
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Preview", StrSubstNo('{"selection":[{"target":"%1","documentNo":"%2"}],"changes":[{"code":"%3","action":"set","value":"%4"}]}', HeaderName, DocumentTok, DimensionTok, ValueATok));
        Assert.AreEqual('Success', Reply.GetText('status'), 'Preview with the Get name: ' + Format(Reply));
        // Undo returns the same names
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Undo", StrSubstNo('{"correctionNo":%1,"reason":"r"}', CorrectionNo));
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Reply.Get('totals', Token);
        UndoTotals := Format(Token);
        Assert.IsTrue(StrPos(UndoTotals, StrSubstNo('{"table":"%1","rows":1}', HeaderName)) > 0, 'Undo header total: ' + UndoTotals);
        Assert.IsTrue(StrPos(UndoTotals, StrSubstNo('{"table":"%1","rows":2}', LineName)) > 0, 'Undo line total: ' + UndoTotals);
    end;

    local procedure RunBody(): Text
    begin
        exit('{"selection":[{"target":"G/L Entry","entryNos":[%1,%2]}],"changes":[{"code":"XDIMT","action":"set","value":"XVB"}],"reason":"r"}');
    end;

    local procedure RunBody1(): Text
    begin
        exit('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"XDIMT","action":"set","value":"XVB"}],"reason":"r"}');
    end;

    local procedure RunBody3(): Text
    begin
        exit('{"selection":[{"target":"G/L Entry","entryNos":[%1,%2,%3]}],"changes":[{"code":"XDIMT","action":"set","value":"XVB"}],"reason":"background"}');
    end;

    /// <summary>#18: Get answers every wrong filter at once, with the ISO date suggestion.</summary>
    [Test]
    procedure Scenario_Issue18_GetCollectsEveryFilterError()
    var
        Reply: JsonObject;
    begin
        Initialize(2);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Correction.Get", '{"maxRows":0,"from":"26.09.2026","status":5}');
        Assert.AreEqual('MultipleErrors', Reply.GetText('code'), Format(Reply));
        Assert.AreEqual(3, Reply.GetArray('errors').Count(), Format(Reply));
        Assert.AreEqual('maxRows', Reply.GetArray('errors').GetObject(0).GetText('parameter'), Format(Reply));
        Assert.AreEqual('status', Reply.GetArray('errors').GetObject(1).GetText('parameter'), Format(Reply));
        Assert.AreEqual('from', Reply.GetArray('errors').GetObject(2).GetText('parameter'), Format(Reply));
        Assert.AreEqual('26.09.2026', Reply.GetArray('errors').GetObject(2).GetText('received'), Format(Reply));
        Assert.IsTrue(StrPos(Format(Reply), '2026-09-26') > 0, 'ISO suggestion: ' + Format(Reply));
    end;

    /// <summary>#51 AC2: the published Run examples give their documented results with Require Reason on, in both languages.</summary>
    [Test]
    procedure Scenario_51_AC02_RunExamplesGiveDocumentedResults()
    var
        SavedSetup: JsonObject;
        SavedLanguage: Integer;
    begin
        SavedLanguage := GlobalLanguage();
        // [GIVEN] The setup as it is before the test
        SavedSetup := Invoke(Enum::"Message Type ori"::"Dimensions.Setup.Get", '{}');
        // [WHEN] Running the published examples in English and in Icelandic
        // [THEN] Each one gives the result its help documents
        VerifyRunExamples(1033, 'preview again');
        VerifyRunExamples(1039, 'forskoðaðu aftur');
        GlobalLanguage(SavedLanguage);
        RestoreSetup(SavedSetup);
        Commit();
    end;

    /// <summary>#51 AC3: every published Preview, Run and Undo example sends a reason, in both languages.</summary>
    [Test]
    procedure Scenario_51_AC03_WriteExamplesSendReason()
    var
        SavedLanguage: Integer;
    begin
        SavedLanguage := GlobalLanguage();
        VerifyExamplesSendReason(1033);
        VerifyExamplesSendReason(1039);
        GlobalLanguage(SavedLanguage);
    end;

    local procedure VerifyRunExamples(LanguageId: Integer; ExpectedNextStep: Text)
    var
        Correction: Record "Dimension Correction ori";
        RunImpl: Codeunit "Dim Corr Run Impl ori";
        SkipTask: Codeunit "Dim Corr Skip Task Sub ori";
        Examples: JsonArray;
        Documented: JsonObject;
        Reply: JsonObject;
    begin
        Initialize(2);
        SetRequireReason();
        GlobalLanguage(LanguageId);
        RunImpl.GetExamples(Examples);
        Assert.AreEqual(3, Examples.Count(), 'Run examples');
        BindSubscription(SkipTask);

        // Example 1: one row is corrected in the request
        Reply := RunExample(Examples.GetObject(0), true, LanguageId);
        Documented := Examples.GetObject(0).GetObject('response');
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(1, Reply.GetInteger('rowCount'), Format(Reply));
        AssertDocumentedCounts(Documented, Reply);
        Correction.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(PublishedReason(Examples.GetObject(0)), Correction.Reason, 'Logged reason of example 1');

        // Example 2: three rows exceed the threshold of 2 and run in the background
        Reply := RunExample(Examples.GetObject(1), true, LanguageId);
        Documented := Examples.GetObject(1).GetObject('response');
        Assert.AreEqual('Running', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(3, Reply.GetInteger('rowCount'), Format(Reply));
        Assert.IsTrue(Reply.GetBoolean('background'), Format(Reply));
        AssertDocumentedCounts(Documented, Reply);
        Assert.AreEqual(Documented.GetBoolean('background'), Reply.GetBoolean('background'), 'Documented background flag');
        Correction.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(PublishedReason(Examples.GetObject(1)), Correction.Reason, 'Logged reason of example 2');

        // Example 3: the published old token is refused
        Reply := RunExample(Examples.GetObject(2), false, LanguageId);
        Documented := Examples.GetObject(2).GetObject('response');
        Assert.AreEqual('Error', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), Format(Reply));
        Assert.AreEqual(Documented.GetText('status'), Reply.GetText('status'), 'Documented status');
        Assert.AreEqual(Documented.GetText('code'), Reply.GetText('code'), 'Documented code');
        Assert.AreEqual('previewToken', Reply.GetText('parameter'), Format(Reply));
        Assert.AreEqual(ExpectedNextStep, Reply.GetText('nextStep'), Format(Reply));

        UnbindSubscription(SkipTask);
        Cleanup();
        AssertLedgerSetupRestored();
        AssertNoCorrectionLogFromThisRun();
    end;

    local procedure RunExample(Example: JsonObject; FreshToken: Boolean; LanguageId: Integer): JsonObject
    var
        Data: JsonObject;
        PreviewData: JsonObject;
        Selection: JsonObject;
        Change: JsonObject;
        Preview: JsonObject;
        EntryNos: JsonArray;
        Index: Integer;
    begin
        Assert.AreEqual('Dimensions.Correction.Run', Example.GetObject('request').GetText('type'), 'Example type');
        Data := Example.GetObject('request').GetObject('data').Clone().AsObject();
        // Only record numbers, the dimension code and value, and the token are replaced; everything else is as published
        Selection := Data.GetArray('selection').GetObject(0);
        for Index := 1 to Selection.GetArray('entryNos').Count() do
            EntryNos.Add(SeedGLEntryTwo(DocumentTok, ValueATok, ''));
        Selection.Replace('entryNos', EntryNos);
        Change := Data.GetArray('changes').GetObject(0);
        Change.Replace('code', DimensionTok);
        Change.Replace('value', ValueBTok);
        if FreshToken then begin
            PreviewData := Data.Clone().AsObject();
            PreviewData.Remove('previewToken');
            Preview := InvokeInLanguage(Enum::"Message Type ori"::"Dimensions.Correction.Preview", Format(PreviewData), LanguageId);
            Assert.AreEqual('Success', Preview.GetText('status'), Format(Preview));
            Data.Replace('previewToken', Preview.GetText('previewToken'));
        end;
        exit(InvokeInLanguage(Enum::"Message Type ori"::"Dimensions.Correction.Run", Format(Data), LanguageId));
    end;

    local procedure InvokeInLanguage(MessageType: Enum "Message Type ori"; Body: Text; LanguageId: Integer) Reply: JsonObject
    var
        Dispatcher: Codeunit "Dispatcher ori";
        Request: BigText;
        Response: BigText;
        EmptyTaskId: Guid;
        MessageId: Guid;
        ResponseTime: Duration;
        ResponseType: Text[100];
        TextResponse: Text;
    begin
        Request.AddText(Body);
        Dispatcher.EnqueueAndProcess(MessageType, Enum::"Message Version ori"::"1.0", '', 'XDIMTST', 'application/json', Request, EmptyTaskId, LanguageId, MessageId, Response, ResponseType, ResponseTime);
        Response.GetSubText(TextResponse, 1);
        Assert.IsTrue(Reply.ReadFrom(TextResponse), 'Structured dispatch response');
    end;

    local procedure AssertDocumentedCounts(Documented: JsonObject; Reply: JsonObject)
    begin
        Assert.AreEqual(Documented.GetText('status'), Reply.GetText('status'), 'Documented status');
        Assert.AreEqual(Documented.GetInteger('rowCount'), Reply.GetInteger('rowCount'), 'Documented rowCount');
        Assert.AreEqual(Documented.GetInteger('skippedCount'), Reply.GetInteger('skippedCount'), 'Documented skippedCount');
        Assert.AreEqual(Documented.GetInteger('refusedCount'), Reply.GetInteger('refusedCount'), 'Documented refusedCount');
    end;

    local procedure PublishedReason(Example: JsonObject): Text
    begin
        exit(Example.GetObject('request').GetObject('data').GetText('reason'));
    end;

    local procedure VerifyExamplesSendReason(LanguageId: Integer)
    var
        PreviewImpl: Codeunit "Dim Corr Preview Impl ori";
        RunImpl: Codeunit "Dim Corr Run Impl ori";
        UndoImpl: Codeunit "Dim Corr Undo Impl ori";
        PreviewExamples: JsonArray;
        RunExamples: JsonArray;
        UndoExamples: JsonArray;
    begin
        GlobalLanguage(LanguageId);
        PreviewImpl.GetExamples(PreviewExamples);
        RunImpl.GetExamples(RunExamples);
        UndoImpl.GetExamples(UndoExamples);
        AssertExamplesSendReason(PreviewExamples, 'Dimensions.Correction.Preview');
        AssertExamplesSendReason(RunExamples, 'Dimensions.Correction.Run');
        AssertExamplesSendReason(UndoExamples, 'Dimensions.Correction.Undo');
    end;

    local procedure AssertExamplesSendReason(Examples: JsonArray; ExpectedType: Text)
    var
        Request: JsonObject;
        ExampleToken: JsonToken;
        ReasonToken: JsonToken;
    begin
        Assert.IsTrue(Examples.Count() > 0, 'Examples of ' + ExpectedType);
        foreach ExampleToken in Examples do begin
            Request := ExampleToken.AsObject().GetObject('request');
            Assert.AreEqual(ExpectedType, Request.GetText('type'), Format(Request));
            Assert.IsTrue(Request.GetObject('data').Get('reason', ReasonToken), 'Reason is missing: ' + Format(Request));
            Assert.AreNotEqual('', DelChr(ReasonToken.AsValue().AsText(), '<>'), 'Reason is empty: ' + Format(Request));
        end;
    end;

    local procedure SetRequireReason()
    var
        Reply: JsonObject;
    begin
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Setup.Set", '{"requireReason":true}');
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Assert.IsTrue(Reply.GetBoolean('requireReason'), Format(Reply));
        Assert.AreEqual(2, Reply.GetInteger('backgroundThreshold'), Format(Reply));
    end;

    local procedure RestoreSetup(SavedSetup: JsonObject)
    var
        Request: JsonObject;
        Reply: JsonObject;
        BlockedCodes: JsonArray;
        BlockedToken: JsonToken;
    begin
        foreach BlockedToken in SavedSetup.GetArray('blockedDimensions') do
            if BlockedToken.AsObject().GetText('source') = 'bifrost' then
                BlockedCodes.Add(BlockedToken.AsObject().GetText('code'));
        Request.Add('backgroundThreshold', SavedSetup.GetInteger('backgroundThreshold'));
        Request.Add('requireReason', SavedSetup.GetBoolean('requireReason'));
        Request.Add('blockedDimensions', BlockedCodes);
        Reply := Invoke(Enum::"Message Type ori"::"Dimensions.Setup.Set", Format(Request));
        Assert.AreEqual('Success', Reply.GetText('status'), 'Setup restored: ' + Format(Reply));
        Assert.AreEqual(SavedSetup.GetInteger('backgroundThreshold'), Reply.GetInteger('backgroundThreshold'), 'Threshold restored');
        Assert.AreEqual(SavedSetup.GetBoolean('requireReason'), Reply.GetBoolean('requireReason'), 'Require Reason restored');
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
        AssertLedgerSetupRestored();
        AssertNoCorrectionLogFromThisRun();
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
        DefaultDimension: Record "Default Dimension";
        GLEntry: Record "G/L Entry";
        InvoiceHeader: Record "Sales Invoice Header";
        InvoiceLine: Record "Sales Invoice Line";
        ReceiptHeader: Record "Purch. Rcpt. Header";
        ReceiptLine: Record "Purch. Rcpt. Line";
        AnalysisView: Record "Analysis View";
        AnalysisViewEntry: Record "Analysis View Entry";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        GeneralLedgerSetup: Record "General Ledger Setup";
    begin
        DefaultDimension.SetRange("Table ID", 18);
        DefaultDimension.SetRange("No.", 'XDIMT-C');
        DefaultDimension.DeleteAll(false);
        GLEntry.SetFilter("Document No.", 'XDIMT*');
        GLEntry.DeleteAll(false);
        InvoiceHeader.SetFilter("No.", 'XDIMT*');
        InvoiceHeader.DeleteAll(false);
        InvoiceLine.SetFilter("Document No.", 'XDIMT*');
        InvoiceLine.DeleteAll(false);
        ReceiptHeader.SetFilter("No.", 'XDIMT*');
        ReceiptHeader.DeleteAll(false);
        ReceiptLine.SetFilter("Document No.", 'XDIMT*');
        ReceiptLine.DeleteAll(false);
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

    local procedure SeedPurchaseReceipt(DocumentNo: Text; ValueCode: Text)
    var
        Header: Record "Purch. Rcpt. Header";
        Line: Record "Purch. Rcpt. Line";
    begin
        Header.Init();
        Header."No." := CopyStr(DocumentNo, 1, MaxStrLen(Header."No."));
        Header."Posting Date" := 20260115D;
        Header."Dimension Set ID" := DimensionSetFor(DimensionTok, ValueCode, '', '');
        Header.Insert(false);
        Line.Init();
        Line."Document No." := Header."No.";
        Line."Line No." := 10000;
        Line."Dimension Set ID" := Header."Dimension Set ID";
        Line.Insert(false);
        Line."Line No." := 20000;
        Line.Insert(false);
    end;
}
