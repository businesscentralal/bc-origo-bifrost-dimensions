namespace Origo.Bifrost.Dimensions.Test;

using Microsoft.Finance.Analysis;
using Microsoft.Finance.Dimension;
using Microsoft.Finance.GeneralLedger.Ledger;
using Microsoft.Finance.GeneralLedger.Setup;
using Microsoft.Sales.History;
using Origo.Bifrost;
using Origo.Bifrost.Dimensions;
using System.TestLibraries.Security.AccessControl;
using System.TestLibraries.Utilities;
using System.Security.User;
using System.Utilities;

/// <summary>
/// Tests Dimensions.Correction.Undo: the undo restores the sets and the global and shortcut fields and is logged as a new
/// correction; a second undo, a running correction, a row changed by a later correction and a blocked dimension are refused
/// with nothing written (a blocked-list refusal names the list and points to Dimensions.Setup.Set, #17); invalid input; the permission sets; help in English and Icelandic. Each test seeds its own XDIMV data,
/// then restores General Ledger Setup and the setup and deletes only the correction-log rows that run created.
/// The undo of a Failed background correction lands with story D4 (#5), which adds background runs.
/// </summary>
codeunit 98380 "Dim Corr Undo Tst ori"
{
    Subtype = Test;
    TestPermissions = Disabled;
    Permissions = tabledata "User Setup" = RIMD,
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
        DocumentTok: Label 'XDIMV-001', Locked = true;
        DimensionTok: Label 'XDIMV', Locked = true;
        ValueATok: Label 'XVA', Locked = true;
        ValueBTok: Label 'XVB', Locked = true;
        ValueCTok: Label 'XVC', Locked = true;
        ViewTok: Label 'XDIMVAV', Locked = true;
        SavedGlobalDim1Code: Code[20];
        SavedShortcutDim1Code: Code[20];
        LedgerSetupSaved: Boolean;
        CorrectionLogFloor: Integer;
        CorrectionLogFloorSet: Boolean;

    /// <summary>AC1/AC3: the undo restores the old sets and the global and shortcut fields, logs a new correction new-to-old and marks the original Undone.</summary>
    [Test]
    procedure Scenario_AC01_UndoRestoresSetsAndGlobalFields()
    var
        GLEntry: Record "G/L Entry";
        Header: Record "Sales Invoice Header";
        Line: Record "Sales Invoice Line";
        Original: Record "Dimension Correction ori";
        Undo: Record "Dimension Correction ori";
        UndoLine: Record "Dim. Correction Line ori";
        Reply: JsonObject;
        EntryNo: Integer;
        CorrectionNo: Integer;
        SetA: Integer;
        SetB: Integer;
    begin
        // [GIVEN] An invoice and a G/L entry of it with XVA, corrected to XVB by Dimensions.Correction.Run
        Initialize();
        SeedSalesInvoice(DocumentTok, ValueATok);
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        SetA := DimensionSetFor(ValueATok);
        SetB := DimensionSetFor(ValueBTok);
        CorrectionNo := RunDocumentCorrection(ValueBTok);
        GLEntry.Get(EntryNo);
        Assert.AreEqual(ValueBTok, GLEntry."Global Dimension 1 Code", 'Corrected before the undo');
        // [WHEN] Undoing it
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"Back to XVA"}', CorrectionNo));
        // [THEN] Every row has its old set and fields again
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(3, Reply.GetInteger('rowCount'), 'Header, line and G/L entry');
        Assert.AreEqual(CorrectionNo, Reply.GetInteger('undoneCorrectionNo'), 'Undone correction');
        GLEntry.Get(EntryNo);
        Assert.AreEqual(SetA, GLEntry."Dimension Set ID", 'G/L entry set restored');
        Assert.AreEqual(ValueATok, GLEntry."Global Dimension 1 Code", 'Global dimension 1 restored');
        Header.Get(DocumentTok);
        Assert.AreEqual(SetA, Header."Dimension Set ID", 'Header set restored');
        Assert.AreEqual(ValueATok, Header."Shortcut Dimension 1 Code", 'Shortcut dimension 1 restored');
        Line.Get(DocumentTok, 10000);
        Assert.AreEqual(SetA, Line."Dimension Set ID", 'Line set restored');
        // [THEN] The undo is a new correction from new to old, and the original is Undone
        Original.Get(CorrectionNo);
        Assert.AreEqual(Original.Status::Undone, Original.Status, 'Original status');
        Undo.Get(Reply.GetInteger('correctionNo'));
        Assert.AreEqual(Undo.Status::Completed, Undo.Status, 'Undo status');
        Assert.AreEqual(StrSubstNo('undo of %1', CorrectionNo), Undo.Source, 'Undo source');
        Assert.AreEqual('Back to XVA', Undo.Reason, 'Undo reason');
        UndoLine.SetRange("Correction No.", Undo."Entry No.");
        Assert.AreEqual(3, UndoLine.Count(), 'Undo lines');
        UndoLine.SetRange("Table No.", 17);
        UndoLine.FindFirst();
        Assert.AreEqual(SetB, UndoLine."Old Dimension Set ID", 'Undo line old = corrected set');
        Assert.AreEqual(SetA, UndoLine."New Dimension Set ID", 'Undo line new = original set');
        Cleanup();
        AssertLedgerSetupRestored();
    end;

    /// <summary>AC2/AC3: a second undo is refused and writes nothing; the undo correction itself can be undone.</summary>
    [Test]
    procedure Scenario_AC02_SecondUndoIsRefused()
    var
        GLEntry: Record "G/L Entry";
        Correction: Record "Dimension Correction ori";
        Reply: JsonObject;
        EntryNo: Integer;
        CorrectionNo: Integer;
        UndoNo: Integer;
        LogCount: Integer;
    begin
        // [GIVEN] A correction that was undone
        Initialize();
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        CorrectionNo := RunEntryCorrection(EntryNo, ValueBTok);
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"r"}', CorrectionNo));
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        UndoNo := Reply.GetInteger('correctionNo');
        Correction.SetFilter("Entry No.", '>%1', CorrectionLogFloor);
        LogCount := Correction.Count();
        // [WHEN] Undoing it again
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"r"}', CorrectionNo));
        // [THEN] PreconditionFailed with a nextStep; no new log entry; the entry keeps its restored set
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), Format(Reply));
        Assert.AreNotEqual('', Reply.GetText('nextStep'), 'Next step');
        Assert.AreEqual(LogCount, Correction.Count(), 'No new log entry');
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(ValueATok), GLEntry."Dimension Set ID", 'Still restored');
        // [THEN] Undoing the undo reapplies the correction
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"r"}', UndoNo));
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(ValueBTok), GLEntry."Dimension Set ID", 'Reapplied');
        Cleanup();
    end;

    /// <summary>AC2: a later correction of the same row blocks the undo of the earlier one; the refusal lists the row.</summary>
    [Test]
    procedure Scenario_AC02_LaterCorrectionBlocksUndo()
    var
        GLEntry: Record "G/L Entry";
        Correction: Record "Dimension Correction ori";
        Reply: JsonObject;
        EntryNo: Integer;
        FirstNo: Integer;
    begin
        // [GIVEN] XVA corrected to XVB, then to XVC
        Initialize();
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        FirstNo := RunEntryCorrection(EntryNo, ValueBTok);
        RunEntryCorrection(EntryNo, ValueCTok);
        // [WHEN] Undoing the first correction
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"r"}', FirstNo));
        // [THEN] PreconditionFailed naming the G/L entry; nothing written; the first correction stays Completed
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), Format(Reply));
        Assert.IsTrue((StrPos(Format(Reply), 'G/L Entry') > 0) and (StrPos(Format(Reply), StrSubstNo(':%1}', EntryNo)) > 0), 'Lists the row: ' + Format(Reply));
        Assert.AreNotEqual('', Reply.GetText('nextStep'), 'Next step');
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(ValueCTok), GLEntry."Dimension Set ID", 'Not changed');
        Correction.Get(FirstNo);
        Assert.AreEqual(Correction.Status::Completed, Correction.Status, 'Still Completed');
        Correction.SetRange(Source, StrSubstNo('undo of %1', FirstNo));
        Assert.IsTrue(Correction.IsEmpty(), 'No undo logged');
        Cleanup();
    end;

    /// <summary>AC2: a blocked dimension, or a dimension on the Bifrost blocked list, refuses the undo with no override.</summary>
    [Test]
    procedure Scenario_AC02_BlockedDimensionRefusesUndo()
    var
        Dimension: Record Dimension;
        GLEntry: Record "G/L Entry";
        Reply: JsonObject;
        EntryNo: Integer;
        CorrectionNo: Integer;
    begin
        // [GIVEN] A correction, then its dimension is blocked
        Initialize();
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        CorrectionNo := RunEntryCorrection(EntryNo, ValueBTok);
        Dimension.Get(DimensionTok);
        Dimension.Blocked := true;
        Dimension.Modify(false);
        // [WHEN] Undoing
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"r"}', CorrectionNo));
        // [THEN] PreconditionFailed; the next step unblocks in BC, never Preview/Run; the entry keeps the corrected set
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), Format(Reply));
        Assert.IsTrue(StrPos(Format(Reply), DimensionTok) > 0, 'Names the dimension: ' + Format(Reply));
        AssertNoDeadEnd(Reply);
        Assert.AreEqual(0, StrPos(Reply.GetText('nextStep'), 'Dimensions.Setup.Set'), 'Not a blocked-list next step: ' + Format(Reply));
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(ValueBTok), GLEntry."Dimension Set ID", 'Not changed');
        // [WHEN] Unblocked, but on the Bifrost correction blocked list
        Dimension.Blocked := false;
        Dimension.Modify(false);
        SetSetup(StrSubstNo('["%1"]', DimensionTok));
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"r"}', CorrectionNo));
        // [THEN] Still refused, naming the list and pointing to Dimensions.Setup.Set
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), Format(Reply));
        Assert.IsTrue(StrPos(Format(Reply), '(bifrost)') > 0, 'Names the list: ' + Format(Reply));
        Assert.IsTrue(StrPos(Reply.GetText('nextStep'), 'Dimensions.Setup.Set') > 0, 'Next step names Setup.Set: ' + Format(Reply));
        AssertNoDeadEnd(Reply);
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(ValueBTok), GLEntry."Dimension Set ID", 'Not changed');
        Cleanup();
    end;

    /// <summary>#17 AC1/AC2/AC4: undoing a correction that only added a blocked-list dimension to an empty set blames the list, not the old set; following nextStep (remove from the list, undo again) succeeds.</summary>
    [Test]
    procedure Scenario_17_AC01_AddedBlockedListDimensionNamesTheList()
    var
        GLEntry: Record "G/L Entry";
        Correction: Record "Dimension Correction ori";
        Reply: JsonObject;
        EntryNo: Integer;
        CorrectionNo: Integer;
        CorrectedSetId: Integer;
    begin
        // [GIVEN] An entry with an empty dimension set, corrected to XDIMV = XVA, then XDIMV is put on the Bifrost blocked list
        Initialize();
        // A preceding dimensioned entry must not leak into the empty-set fixture via FindLast.
        SeedGLEntry(DocumentTok + '-PREV', ValueBTok);
        EntryNo := SeedGLEntryWithoutDimensions(DocumentTok);
        GLEntry.Get(EntryNo);
        Assert.AreEqual(0, GLEntry."Dimension Set ID", 'Fixture starts with an empty dimension set');
        Assert.AreEqual('', GLEntry."Global Dimension 1 Code", 'Fixture starts without global dimension 1');
        Assert.AreEqual('', GLEntry."Global Dimension 2 Code", 'Fixture starts without global dimension 2');
        CorrectionNo := RunEntryCorrection(EntryNo, ValueATok);
        GLEntry.Get(EntryNo);
        CorrectedSetId := GLEntry."Dimension Set ID";
        AssertSetIsOnly(CorrectedSetId, ValueATok);
        SetSetup(StrSubstNo('["%1"]', DimensionTok));
        // [WHEN] Undoing
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"r"}', CorrectionNo));
        // [THEN] PreconditionFailed naming the dimension and the list, not the old set; nextStep names Dimensions.Setup.Set
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), Format(Reply));
        Assert.IsTrue(StrPos(Reply.GetText('error'), DimensionTok) > 0, 'Names the dimension: ' + Format(Reply));
        Assert.IsTrue(StrPos(Reply.GetText('error'), 'The undo changes dimension') > 0, 'Explains the blocked-list finding: ' + Format(Reply));
        Assert.IsTrue(StrPos(Reply.GetText('error'), '(bifrost)') > 0, 'Names the list: ' + Format(Reply));
        Assert.AreEqual(0, StrPos(Reply.GetText('error'), 'old dimension set'), 'Does not blame the old set: ' + Format(Reply));
        Assert.AreEqual(0, StrPos(Reply.GetText('error'), 'Gamla víddarsettið'), 'Does not blame the old set (is-IS): ' + Format(Reply));
        Assert.IsTrue(StrPos(Reply.GetText('nextStep'), 'Dimensions.Setup.Set') > 0, 'Next step names Setup.Set: ' + Format(Reply));
        AssertNoDeadEnd(Reply);
        GLEntry.Get(EntryNo);
        Assert.AreEqual(CorrectedSetId, GLEntry."Dimension Set ID", 'Not changed');
        // [WHEN] Following nextStep: remove the dimension from the list and undo again
        SetSetup('[]');
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"r"}', CorrectionNo));
        // [THEN] Success; the entry is back on the empty set and the correction is Undone
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        GLEntry.Get(EntryNo);
        Assert.AreEqual(0, GLEntry."Dimension Set ID", 'Empty set restored');
        Assert.AreEqual('', GLEntry."Global Dimension 1 Code", 'Global dimension 1 cleared');
        Correction.Get(CorrectionNo);
        Assert.AreEqual(Correction.Status::Undone, Correction.Status, 'Undone');
        Cleanup();
    end;

    /// <summary>#17 AC3: a BC-blocked value in the restored set refuses with its own message and next step, not the blocked-list one and not Preview/Run.</summary>
    [Test]
    procedure Scenario_17_AC03_BlockedValueInRestoredSetHasItsOwnMessage()
    var
        DimensionValue: Record "Dimension Value";
        GLEntry: Record "G/L Entry";
        Reply: JsonObject;
        EntryNo: Integer;
        CorrectionNo: Integer;
    begin
        // [GIVEN] XVA corrected to XVB, then value XVA is blocked in BC
        Initialize();
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        CorrectionNo := RunEntryCorrection(EntryNo, ValueBTok);
        DimensionValue.Get(DimensionTok, ValueATok);
        DimensionValue.Blocked := true;
        DimensionValue.Modify(false);
        // [WHEN] Undoing
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"r"}', CorrectionNo));
        // [THEN] PreconditionFailed naming the value, not a blocked list; no Preview/Run dead end
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), Format(Reply));
        Assert.IsTrue(StrPos(Reply.GetText('error'), ValueATok) > 0, 'Names the value: ' + Format(Reply));
        Assert.AreEqual(0, StrPos(Reply.GetText('error'), '(bifrost)'), 'Not a blocked-list finding: ' + Format(Reply));
        Assert.AreEqual(0, StrPos(Reply.GetText('nextStep'), 'Dimensions.Setup.Set'), 'Not a blocked-list next step: ' + Format(Reply));
        AssertNoDeadEnd(Reply);
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(ValueBTok), GLEntry."Dimension Set ID", 'Not changed');
        Cleanup();
    end;

    /// <summary>AC1/AC2: invalid input and a running correction are refused with typed errors and write nothing.</summary>
    [Test]
    procedure Scenario_AC02_InvalidInputAndRunningAreRefused()
    var
        Correction: Record "Dimension Correction ori";
        GLEntry: Record "G/L Entry";
        Reply: JsonObject;
        EntryNo: Integer;
        CorrectionNo: Integer;
    begin
        Initialize();
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        CorrectionNo := RunEntryCorrection(EntryNo, ValueBTok);
        Reply := Invoke('{"reason":"r"}');
        Assert.AreEqual('MissingParameter', Reply.GetText('code'), 'Missing correctionNo: ' + Format(Reply));
        Reply := Invoke('{"correctionNo":"abc","reason":"r"}');
        Assert.AreEqual('InvalidParameterFormat', Reply.GetText('code'), 'Text correctionNo: ' + Format(Reply));
        Reply := Invoke('{"correctionNo":-1,"reason":"r"}');
        Assert.AreEqual('InvalidParameterFormat', Reply.GetText('code'), 'Negative correctionNo: ' + Format(Reply));
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"r"}', CorrectionNo + 100000));
        Assert.AreEqual('RecordNotFound', Reply.GetText('code'), 'Unknown correction: ' + Format(Reply));
        Correction.Get(CorrectionNo);
        Correction.Status := Correction.Status::Running;
        Correction.Modify(false);
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"r"}', CorrectionNo));
        Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), 'Running: ' + Format(Reply));
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(ValueBTok), GLEntry."Dimension Set ID", 'Not changed');
        Cleanup();
    end;

    /// <summary>AC3: undoing a G/L Entry correction updates the analysis views that include the dimension.</summary>
    [Test]
    procedure Scenario_AC03_AnalysisViewIsUpdated()
    var
        AnalysisView: Record "Analysis View";
        Reply: JsonObject;
        EntryNo: Integer;
        CorrectionNo: Integer;
    begin
        Initialize();
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        CorrectionNo := RunEntryCorrection(EntryNo, ValueBTok);
        AnalysisView.Init();
        AnalysisView.Code := ViewTok;
        AnalysisView.Name := ViewTok;
        AnalysisView."Account Filter" := 'XNOACCOUNT';
        AnalysisView."Dimension 1 Code" := DimensionTok;
        AnalysisView.Insert(false);
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"r"}', CorrectionNo));
        Assert.AreEqual('Success', Reply.GetText('status'), Format(Reply));
        Assert.AreEqual(1, Reply.GetArray('analysisViews').Count(), 'Updated views: ' + Format(Reply));
        Cleanup();
    end;

    /// <summary>The Read set cannot undo; the Full set can.</summary>
    [Test]
    procedure Permissions_ReadCannotUndoFullCan()
    var
        LowerPermissions: Codeunit "Library - Lower Permissions";
        UndoType: Interface "Msg Interface ori";
        ReadEnabled: Boolean;
        FullEnabled: Boolean;
    begin
        UndoType := Enum::"Message Type ori"::"Dimensions.Correction.Undo";
        LowerPermissions.SetExactPermissionSet('BIFROST DIMRead ori');
        ReadEnabled := UndoType.IsEnabled();
        LowerPermissions.SetExactPermissionSet('BIFROST DIMFull ori');
        FullEnabled := UndoType.IsEnabled();
        LowerPermissions.SetOutsideO365Scope();
        Assert.IsFalse(ReadEnabled, 'Undo is not enabled for the Read set');
        Assert.IsTrue(FullEnabled, 'Undo is enabled for the Full set');
    end;

    /// <summary>AC4: help in English and Icelandic.</summary>
    [Test]
    procedure Scenario_AC04_HelpInEnglishAndIcelandic()
    var
        Impl: Codeunit "Dim Corr Undo Impl ori";
        Parameters: JsonArray;
        Response: JsonObject;
        Examples: JsonArray;
        Errors: JsonArray;
        Notes: Text;
        SavedLanguage: Integer;
    begin
        SavedLanguage := GlobalLanguage();
        GlobalLanguage(1033);
        Assert.IsTrue(Impl.GetParameters(Parameters), 'Parameters chapter');
        Assert.IsTrue(Impl.GetResponse(Response), 'Response chapter');
        Assert.IsTrue(Impl.GetErrors(Errors), 'Errors chapter');
        Assert.IsTrue(Impl.GetExamples(Examples), 'Examples chapter');
        Assert.IsTrue(Impl.GetNotes(Notes), 'Notes chapter');
        Assert.IsTrue(StrPos(Impl.GetKeywords(), 'undo dimension correction') > 0, 'English keywords');
        Assert.IsTrue(StrPos(Impl.GetDescription(), 'Undoes') > 0, 'English description');
        GlobalLanguage(1039);
        Assert.IsTrue(StrPos(Impl.GetKeywords(), 'afturkalla víddaleiðréttingu') > 0, 'Icelandic keywords: ' + Impl.GetKeywords());
        Assert.IsTrue(StrPos(Impl.GetDescription(), 'Afturkallar') > 0, 'Icelandic description');
        GlobalLanguage(SavedLanguage);
    end;

    local procedure RunEntryCorrection(EntryNo: Integer; ValueCode: Text): Integer
    begin
        exit(RunCorrection(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}],"reason":"r"}', EntryNo, DimensionTok, ValueCode)));
    end;

    local procedure RunDocumentCorrection(ValueCode: Text): Integer
    begin
        exit(RunCorrection(StrSubstNo('{"selection":[{"documentNo":"%1"}],"changes":[{"code":"%2","action":"set","value":"%3"}],"reason":"r"}', DocumentTok, DimensionTok, ValueCode)));
    end;

    local procedure RunCorrection(Body: Text): Integer
    var
        Reply: JsonObject;
    begin
        Reply := Dispatch(Enum::"Message Type ori"::"Dimensions.Correction.Run", Body);
        Assert.AreEqual('Success', Reply.GetText('status'), 'Run: ' + Format(Reply));
        exit(Reply.GetInteger('correctionNo'));
    end;

    /// <summary>#18: a refused Undo answers every problem and writes nothing.</summary>
    [Test]
    procedure Scenario_Issue18_MultipleErrorsWriteNothing()
    var
        Correction: Record "Dimension Correction ori";
        Reply: JsonObject;
        Before: Integer;
    begin
        Initialize();
        Before := Correction.Count();
        Reply := Invoke('{"correctionNo":"abc","reason":5}');
        AssertCollected(Reply, 2);
        AssertCollectedError(Reply, 0, 'InvalidParameterFormat', 'correctionNo', 'abc');
        AssertCollectedError(Reply, 1, 'InvalidParameterFormat', 'reason', '5');
        Assert.AreEqual(Before, Correction.Count(), 'Nothing is written');
    end;

    /// <summary>#21 AC4/AC5/AC7: one closed logged row refuses the whole undo, then reopening permits restoration.</summary>
    [Test]
    procedure Scenario_21_AC04_ClosedPeriodUndoIsAtomic()
    var
        SavedGL: Record "General Ledger Setup";
        SavedUser: Record "User Setup";
        GLEntry: Record "G/L Entry";
        Header: Record "Sales Invoice Header";
        Correction: Record "Dimension Correction ori";
        HadUser: Boolean;
        EntryNo: Integer;
        CorrectionNo: Integer;
        SavedLanguage: Integer;
        Language: Integer;
        LogCount: Integer;
        Reply: JsonObject;
    begin
        Initialize();
        SavePeriod(SavedGL, SavedUser, HadUser);
        SetPeriod(0D, 0D, true);
        SetPeriod(0D, 0D, false);
        SeedSalesInvoice(DocumentTok, ValueATok);
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        CorrectionNo := RunDocumentCorrection(ValueBTok);
        LogCount := Correction.Count();
        // Keep the document inside the period: only the G/L row is now closed.
        Header.Get(DocumentTok);
        Header."Posting Date" := 20260116D;
        Header.Modify(false);
        SetPeriod(20260116D, 0D, false);
        SavedLanguage := GlobalLanguage();
        for Language := 1 to 2 do begin
            if Language = 1 then
                GlobalLanguage(1033)
            else
                GlobalLanguage(1039);
            Reply := InvokeInCurrentLanguage(Enum::"Message Type ori"::"Dimensions.Correction.Undo", StrSubstNo('{"correctionNo":%1,"reason":"Xperiod test"}', CorrectionNo));
            Assert.AreEqual('PreconditionFailed', Reply.GetText('code'), 'Closed period refusal');
            Assert.IsTrue(Reply.GetText('error').Contains('G/L Entry'), 'Names refused row');
            Assert.IsTrue(Reply.GetText('error').Contains(Format(20260115D)), 'Names posting date');
            Assert.IsTrue(Reply.GetText('error').Contains(Format(20260116D)), 'Names period');
            Assert.AreEqual(LogCount, Correction.Count(), 'No undo log');
            GLEntry.Get(EntryNo);
            Assert.AreEqual(DimensionSetFor(ValueBTok), GLEntry."Dimension Set ID", 'Closed row unchanged');
            Header.Get(DocumentTok);
            Assert.AreEqual(DimensionSetFor(ValueBTok), Header."Dimension Set ID", 'Open row unchanged too');
            Correction.Get(CorrectionNo);
            Assert.AreEqual(Correction.Status::Completed, Correction.Status, 'Original not undone');
        end;
        GlobalLanguage(SavedLanguage);
        SetPeriod(0D, 0D, false);
        Reply := Invoke(StrSubstNo('{"correctionNo":%1,"reason":"Xperiod opened"}', CorrectionNo));
        Assert.AreEqual('Success', Reply.GetText('status'), 'Reopening allows undo');
        GLEntry.Get(EntryNo);
        Assert.AreEqual(DimensionSetFor(ValueATok), GLEntry."Dimension Set ID", 'Old set restored');
        RestorePeriod(SavedGL, SavedUser, HadUser);
        Cleanup();
    end;

    // Message types have no page action. Dispatch with an explicit LCID rather than the company's default language.
    local procedure InvokeInCurrentLanguage(MessageType: Enum "Message Type ori"; Body: Text) Reply: JsonObject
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
        Dispatcher.EnqueueAndProcess(MessageType, Enum::"Message Version ori"::"1.0", '', 'XDIM21TST', 'application/json', Request, TaskId, GlobalLanguage(), MessageId, ResponseBlob, ResponseType, ResponseTime, true);
        ResponseBlob.CreateInStream(ResponseStream);
        Assert.IsTrue(Reply.ReadFrom(ResponseStream), 'Structured response in the requested language');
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

    local procedure Initialize()
    var
        Dimension: Record Dimension;
        GeneralLedgerSetup: Record "General Ledger Setup";
        Correction: Record "Dimension Correction ori";
    begin
        if not CorrectionLogFloorSet then begin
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
        InsertDimension(DimensionTok);
        InsertValue(ValueATok);
        InsertValue(ValueBTok);
        InsertValue(ValueCTok);
        Dimension.Get(DimensionTok);
        Dimension.Blocked := false;
        Dimension.Modify(false);
        GeneralLedgerSetup.Get();
        GeneralLedgerSetup."Global Dimension 1 Code" := DimensionTok;
        GeneralLedgerSetup."Shortcut Dimension 1 Code" := DimensionTok;
        GeneralLedgerSetup.Modify(false);
    end;

    local procedure Cleanup()
    var
        GLEntry: Record "G/L Entry";
        InvoiceHeader: Record "Sales Invoice Header";
        InvoiceLine: Record "Sales Invoice Line";
        AnalysisView: Record "Analysis View";
        AnalysisViewEntry: Record "Analysis View Entry";
        Correction: Record "Dimension Correction ori";
        CorrectionLine: Record "Dim. Correction Line ori";
        GeneralLedgerSetup: Record "General Ledger Setup";
    begin
        GLEntry.SetFilter("Document No.", 'XDIMV*');
        GLEntry.DeleteAll(false);
        InvoiceHeader.SetFilter("No.", 'XDIMV*');
        InvoiceHeader.DeleteAll(false);
        InvoiceLine.SetFilter("Document No.", 'XDIMV*');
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
        SetSetup('[]');
    end;

    local procedure AssertLedgerSetupRestored()
    var
        GeneralLedgerSetup: Record "General Ledger Setup";
    begin
        GeneralLedgerSetup.Get();
        Assert.AreEqual(SavedGlobalDim1Code, GeneralLedgerSetup."Global Dimension 1 Code", 'Global dimension 1 restored');
        Assert.AreEqual(SavedShortcutDim1Code, GeneralLedgerSetup."Shortcut Dimension 1 Code", 'Shortcut dimension 1 restored');
    end;

    local procedure SetSetup(BlockedList: Text)
    var
        Reply: JsonObject;
    begin
        Reply := Dispatch(Enum::"Message Type ori"::"Dimensions.Setup.Set", StrSubstNo('{"requireReason":true,"backgroundThreshold":10,"blockedDimensions":%1}', BlockedList));
        Assert.AreEqual('Success', Reply.GetText('status'), 'Setup set: ' + Format(Reply));
    end;

    local procedure Invoke(Body: Text): JsonObject
    begin
        exit(Dispatch(Enum::"Message Type ori"::"Dimensions.Correction.Undo", Body));
    end;

    local procedure Dispatch(MessageType: Enum "Message Type ori"; Body: Text) Reply: JsonObject
    var
        Dispatcher: Codeunit "Dispatcher ori";
        Request: BigText;
        Response: BigText;
        ResponseType: Text[100];
        TextResponse: Text;
    begin
        Request.AddText(Body);
        Dispatcher.Execute(MessageType, Enum::"Message Version ori"::"1.0", '', 'XDIMVTST', 'application/json', Request, Response, ResponseType, true);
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

    local procedure InsertValue(ValueCode: Text)
    var
        DimensionValue: Record "Dimension Value";
    begin
        if DimensionValue.Get(DimensionTok, ValueCode) then begin
            DimensionValue.Blocked := false;
            DimensionValue.Modify(false);
            exit;
        end;
        DimensionValue.Init();
        DimensionValue."Dimension Code" := DimensionTok;
        DimensionValue.Code := CopyStr(ValueCode, 1, MaxStrLen(DimensionValue.Code));
        DimensionValue.Insert(true);
    end;

    local procedure DimensionSetFor(ValueCode: Text): Integer
    var
        TempSetEntry: Record "Dimension Set Entry" temporary;
        DimensionValue: Record "Dimension Value";
        DimensionManagement: Codeunit DimensionManagement;
    begin
        DimensionValue.Get(DimensionTok, ValueCode);
        TempSetEntry.Init();
        TempSetEntry."Dimension Code" := DimensionValue."Dimension Code";
        TempSetEntry."Dimension Value Code" := DimensionValue.Code;
        TempSetEntry."Dimension Value ID" := DimensionValue."Dimension Value ID";
        TempSetEntry.Insert();
        exit(DimensionManagement.GetDimensionSetID(TempSetEntry));
    end;

    local procedure AssertSetIsOnly(SetId: Integer; ValueCode: Text)
    var
        DimensionSetEntry: Record "Dimension Set Entry";
    begin
        DimensionSetEntry.SetRange("Dimension Set ID", SetId);
        Assert.AreEqual(1, DimensionSetEntry.Count(), StrSubstNo('Dimension set %1 holds only %2', SetId, DimensionTok));
        DimensionSetEntry.FindFirst();
        Assert.AreEqual(DimensionTok, Format(DimensionSetEntry."Dimension Code"), StrSubstNo('Dimension set %1 code', SetId));
        Assert.AreEqual(ValueCode, Format(DimensionSetEntry."Dimension Value Code"), StrSubstNo('Dimension set %1 value', SetId));
    end;

    local procedure SeedGLEntry(DocumentNo: Text; ValueCode: Text): Integer
    var
        GLEntry: Record "G/L Entry";
    begin
        if GLEntry.FindLast() then
            GLEntry."Entry No." += 1
        else
            GLEntry."Entry No." := 1;
        // FindLast loads all fields; reset them while retaining the new primary key.
        GLEntry.Init();
        GLEntry."Document No." := CopyStr(DocumentNo, 1, MaxStrLen(GLEntry."Document No."));
        GLEntry."Posting Date" := 20260115D;
        GLEntry.Description := 'Dimensions undo test';
        GLEntry."Dimension Set ID" := DimensionSetFor(ValueCode);
        GLEntry."Global Dimension 1 Code" := CopyStr(ValueCode, 1, MaxStrLen(GLEntry."Global Dimension 1 Code"));
        GLEntry.Insert(false);
        exit(GLEntry."Entry No.");
    end;

    local procedure SeedGLEntryWithoutDimensions(DocumentNo: Text): Integer
    var
        GLEntry: Record "G/L Entry";
    begin
        if GLEntry.FindLast() then
            GLEntry."Entry No." += 1
        else
            GLEntry."Entry No." := 1;
        // FindLast loads all fields; reset them while retaining the new primary key.
        GLEntry.Init();
        GLEntry."Document No." := CopyStr(DocumentNo, 1, MaxStrLen(GLEntry."Document No."));
        GLEntry."Posting Date" := 20260115D;
        GLEntry.Description := 'Dimensions undo test';
        GLEntry.Insert(false);
        exit(GLEntry."Entry No.");
    end;

    local procedure AssertNoDeadEnd(Reply: JsonObject)
    begin
        Assert.AreNotEqual('', Reply.GetText('nextStep'), 'Next step: ' + Format(Reply));
        Assert.AreEqual(0, StrPos(Reply.GetText('nextStep'), 'Dimensions.Correction.Preview'), 'No Preview/Run dead end: ' + Format(Reply));
    end;

    local procedure SeedSalesInvoice(DocumentNo: Text; ValueCode: Text)
    var
        Header: Record "Sales Invoice Header";
        Line: Record "Sales Invoice Line";
    begin
        Header.Init();
        Header."No." := CopyStr(DocumentNo, 1, MaxStrLen(Header."No."));
        Header."Posting Date" := 20260115D;
        Header."Dimension Set ID" := DimensionSetFor(ValueCode);
        Header.Insert(false);
        Line.Init();
        Line."Document No." := Header."No.";
        Line."Line No." := 10000;
        Line."Dimension Set ID" := Header."Dimension Set ID";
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
