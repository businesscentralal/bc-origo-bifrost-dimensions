namespace Origo.Bifrost.Dimensions.Test;

using Origo.Bifrost;
using Origo.Bifrost.Dimensions;
using Microsoft.Finance.Dimension;
using Microsoft.Finance.GeneralLedger.Ledger;
using Microsoft.Finance.GeneralLedger.Setup;
using Microsoft.Sales.History;
using Microsoft.Sales.Receivables;
using System.TestLibraries.Security.AccessControl;
using System.TestLibraries.Utilities;
using System.Security.User;
using System.Utilities;

/// <summary>
/// Tests Dimensions.Correction.Preview: the cascade rule, every validation rule, set and remove, the reason requirement,
/// the preview token, the row limit and that no ledger or document row changes. Each test seeds its own XDIMT data.
/// </summary>
codeunit 98330 "Dim Corr Preview Tst ori"
{
    Subtype = Test;
    TestPermissions = Disabled;
    Permissions = tabledata "User Setup" = RIMD,
                  tabledata "G/L Entry" = RIMD,
                  tabledata "Cust. Ledger Entry" = RIMD,
                  tabledata "Sales Invoice Header" = RIMD,
                  tabledata "Sales Invoice Line" = RIMD,
                  tabledata Dimension = RIMD,
                  tabledata "Dimension Value" = RIMD,
                  tabledata "Dimension Set Entry" = RIMD,
                  tabledata "Dimension Combination" = RIMD,
                  tabledata "Default Dimension" = RIMD,
                  tabledata "General Ledger Setup" = RIMD;

    var
        Assert: Codeunit "Library Assert";
        DocumentTok: Label 'XDIMT-001', Locked = true;
        DimensionTok: Label 'XDIMT', Locked = true;
        OtherDimensionTok: Label 'XDIMU', Locked = true;
        ValueATok: Label 'XVA', Locked = true;
        ValueBTok: Label 'XVB', Locked = true;
        ValueHeadingTok: Label 'XVH', Locked = true;
        OtherValueTok: Label 'XUA', Locked = true;
        CustomerTok: Label 'XDIMT-C', Locked = true;

    /// <summary>AC2/AC7: header lines with the header's set cascade; a line with its own dimensions is skipped.</summary>
    [Test]
    procedure Scenario_AC02_CascadeSkipsLineWithOwnDimensions()
    var
        Reply: JsonObject;
    begin
        // [GIVEN] An invoice with XVA, a line with XVA and a line with its own XVB
        Initialize(false);
        SeedSalesInvoice(DocumentTok, ValueATok, ValueATok, ValueBTok);
        // [WHEN] Previewing XDIMT=XVB... on the header selection
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"Sales Invoice","entryNos":["%1"]}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', DocumentTok, DimensionTok, ValueBTok));
        // [THEN] Header and line 10000 are ok, line 20000 is skipped as own dimensions
        AssertSuccess(Reply);
        Assert.AreEqual(3, Reply.GetInteger('rowCount'), 'Header and two lines');
        Assert.AreEqual('ok', RowStatus(Reply, 'Sales Invoice', 'No.', DocumentTok), 'Header');
        Assert.AreEqual('ok', RowStatus(Reply, 'Sales Invoice Line', 'Line No.', '10000'), 'Line with the header set');
        Assert.AreEqual('skipped', RowStatus(Reply, 'Sales Invoice Line', 'Line No.', '20000'), 'Line with own dimensions');
        Assert.AreEqual('own dimensions', RowReason(Reply, 'Sales Invoice Line', 'Line No.', '20000'), 'Reason');
        Assert.AreEqual(1, Reply.GetInteger('skippedCount'), 'Skipped total');
    end;

    /// <summary>AC1/AC2: a document selection takes the header, lines and ledger entries; ledger entries follow the header's set.</summary>
    [Test]
    procedure Scenario_AC02_DocumentSelectionIncludesLedgerEntries()
    var
        Reply: JsonObject;
        FollowEntryNo: Integer;
        OwnEntryNo: Integer;
    begin
        // [GIVEN] An invoice with XVA and two G/L entries of the same document, one with XVA and one with XVB
        Initialize(false);
        SeedSalesInvoice(DocumentTok, ValueATok, ValueATok, ValueATok);
        FollowEntryNo := SeedGLEntry(DocumentTok, ValueATok);
        OwnEntryNo := SeedGLEntry(DocumentTok, ValueBTok);
        // [WHEN] Previewing a removal on the document
        Reply := Invoke(StrSubstNo('{"selection":[{"documentNo":"%1"}],"changes":[{"code":"%2","action":"remove"}]}', DocumentTok, DimensionTok));
        // [THEN] The entry with the header set is ok, the other is skipped
        AssertSuccess(Reply);
        Assert.AreEqual('ok', RowStatus(Reply, 'G/L Entry', 'Entry No.', Format(FollowEntryNo)), 'Entry with the header set');
        Assert.AreEqual('skipped', RowStatus(Reply, 'G/L Entry', 'Entry No.', Format(OwnEntryNo)), 'Entry with own set');
        Assert.AreEqual('ok', RowStatus(Reply, 'Sales Invoice', 'No.', DocumentTok), 'Header');
    end;

    /// <summary>AC1/AC4: set replaces and adds a value, remove deletes it; the response carries old and new lists and set id.</summary>
    [Test]
    procedure Scenario_AC04_SetAndRemoveShapeTheNewList()
    var
        Reply: JsonObject;
        Row: JsonObject;
        EntryNo: Integer;
    begin
        // [GIVEN] A G/L entry with XDIMT=XVA and XDIMU=XUA
        Initialize(false);
        EntryNo := SeedGLEntryTwo(DocumentTok, ValueATok, OtherValueTok);
        // [WHEN] Setting XDIMT to XVB
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', EntryNo, DimensionTok, ValueBTok));
        // [THEN] The value is replaced and the other dimension kept
        AssertSuccess(Reply);
        Row := Reply.GetArray('rows').GetObject(0);
        Assert.AreEqual('ok', Row.GetText('status'), 'Status');
        Assert.AreEqual(2, Row.GetArray('oldDimensions').Count(), 'Old list');
        Assert.AreEqual(2, Row.GetArray('newDimensions').Count(), 'New list');
        Assert.IsTrue(Row.GetInteger('newDimensionSetId') > 0, 'New set id');
        Assert.AreNotEqual(Row.GetInteger('dimensionSetId'), Row.GetInteger('newDimensionSetId'), 'Set changes');
        Assert.AreEqual(1, Reply.GetArray('totals').Count(), 'Totals per table');
        Assert.AreNotEqual('', Reply.GetText('previewToken'), 'Token');
        Assert.AreNotEqual('', Reply.GetText('expiresAt'), 'Expiry');
        // [WHEN] Removing XDIMT
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"remove"}]}', EntryNo, DimensionTok));
        // [THEN] One dimension is left
        Assert.AreEqual(1, Reply.GetArray('rows').GetObject(0).GetArray('newDimensions').Count(), 'Removed');
        // [WHEN] Setting the value it already has
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', EntryNo, DimensionTok, ValueATok));
        // [THEN] The row is skipped as unchanged
        Assert.AreEqual('skipped', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Unchanged');
        Assert.AreEqual('unchanged', Reply.GetArray('rows').GetObject(0).GetText('reason'), 'Unchanged reason');
    end;

    /// <summary>AC1: reason is required when the setup says so and optional otherwise.</summary>
    [Test]
    procedure Scenario_AC01_ReasonRequiredBySetup()
    var
        Reply: JsonObject;
        EntryNo: Integer;
    begin
        // [GIVEN] A setup that requires a reason
        Initialize(true);
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        // [WHEN] Previewing without reason
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"remove"}]}', EntryNo, DimensionTok));
        // [THEN] The call is refused
        AssertRefusal(Reply, 'MissingParameter');
        // [WHEN] Sending a reason
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"remove"}],"reason":"Wrong department"}', EntryNo, DimensionTok));
        // [THEN] The preview succeeds
        AssertSuccess(Reply);
    end;

    /// <summary>AC3/AC7: dimension and value rules refuse the row with table, key, rule and next step.</summary>
    [Test]
    procedure Scenario_AC03_DimensionAndValueRulesRefuse()
    var
        Dimension: Record Dimension;
        DimensionValue: Record "Dimension Value";
        Reply: JsonObject;
        Failure: JsonObject;
        EntryNo: Integer;
    begin
        // [GIVEN] A G/L entry
        Initialize(false);
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        // [THEN] Unknown dimension, unknown value, blocked dimension, correction-blocked dimension, blocked value and a heading value are all refused
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"XNOPE","action":"set","value":"A"}]}', EntryNo));
        Failure := FirstFailure(Reply);
        Assert.AreEqual('DimensionExists', Failure.GetText('rule'), 'Unknown dimension');
        Assert.AreEqual('G/L Entry', Failure.GetText('table'), 'Failure names the table');
        Assert.IsTrue(Failure.GetObject('key').Contains('Entry No.'), 'Failure names the key');
        Assert.AreNotEqual('', Failure.GetText('nextStep'), 'Next step');
        Assert.AreEqual('refused', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Row refused');
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"NOVALUE"}]}', EntryNo, DimensionTok));
        Assert.AreEqual('DimensionValueExists', FirstFailure(Reply).GetText('rule'), 'Unknown value');
        Dimension.Get(DimensionTok);
        Dimension.Blocked := true;
        Dimension.Modify();
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"remove"}]}', EntryNo, DimensionTok));
        Assert.AreEqual('DimensionBlocked', FirstFailure(Reply).GetText('rule'), 'Blocked dimension');
        Dimension.Blocked := false;
        Dimension.Modify();
        SetSetup(false, StrSubstNo('["%1"]', DimensionTok));
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"remove"}]}', EntryNo, DimensionTok));
        Assert.AreEqual('DimensionBlocked', FirstFailure(Reply).GetText('rule'), 'Correction blocked dimension');
        SetSetup(false, '[]');
        DimensionValue.Get(DimensionTok, ValueBTok);
        DimensionValue.Blocked := true;
        DimensionValue.Modify();
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', EntryNo, DimensionTok, ValueBTok));
        Assert.AreEqual('DimensionValueBlocked', FirstFailure(Reply).GetText('rule'), 'Blocked value');
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', EntryNo, DimensionTok, ValueHeadingTok));
        Assert.AreEqual('DimensionValueType', FirstFailure(Reply).GetText('rule'), 'Heading value');
    end;

    /// <summary>AC3: a new set that breaks the combination rules is refused.</summary>
    [Test]
    procedure Scenario_AC03_CombinationRuleRefuses()
    var
        Combination: Record "Dimension Combination";
        Reply: JsonObject;
        EntryNo: Integer;
    begin
        // [GIVEN] An entry with XDIMU=XUA and a blocked combination of XDIMT and XDIMU
        Initialize(false);
        EntryNo := SeedGLEntryTwo(DocumentTok, '', OtherValueTok);
        Combination.Init();
        Combination."Dimension 1 Code" := DimensionTok;
        Combination."Dimension 2 Code" := OtherDimensionTok;
        Combination."Combination Restriction" := Combination."Combination Restriction"::Blocked;
        Combination.Insert();
        // [WHEN] Adding XDIMT
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', EntryNo, DimensionTok, ValueATok));
        // [THEN] The row is refused by the combination rule
        AssertSuccess(Reply);
        Assert.AreEqual('refused', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Refused');
        Assert.AreEqual('DimensionCombination', FirstFailure(Reply).GetText('rule'), 'Rule');
    end;

    /// <summary>AC3: default dimension Value Posting rules (Code Mandatory, Same Code, No Code) are enforced for the source.</summary>
    [Test]
    procedure Scenario_AC03_ValuePostingRulesRefuse()
    var
        DefaultDimension: Record "Default Dimension";
        Reply: JsonObject;
        EntryNo: Integer;
    begin
        // [GIVEN] A customer ledger entry for a customer whose default dimension XDIMT is Code Mandatory
        Initialize(false);
        EntryNo := SeedCustEntry(ValueATok);
        DefaultDimension.Init();
        DefaultDimension."Table ID" := 18;
        DefaultDimension."No." := CustomerTok;
        DefaultDimension."Dimension Code" := DimensionTok;
        DefaultDimension."Value Posting" := DefaultDimension."Value Posting"::"Code Mandatory";
        DefaultDimension.Insert();
        // [THEN] Removing the dimension is refused, replacing it is allowed
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"Cust. Ledger Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"remove"}]}', EntryNo, DimensionTok));
        Assert.AreEqual('ValuePosting', FirstFailure(Reply).GetText('rule'), 'Code Mandatory');
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"Cust. Ledger Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', EntryNo, DimensionTok, ValueBTok));
        Assert.AreEqual('ok', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Replacement allowed');
        // [WHEN] The rule is Same Code with value XVA
        DefaultDimension."Value Posting" := DefaultDimension."Value Posting"::"Same Code";
        DefaultDimension."Dimension Value Code" := ValueATok;
        DefaultDimension.Modify();
        // [THEN] Another value is refused
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"Cust. Ledger Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', EntryNo, DimensionTok, ValueBTok));
        Assert.AreEqual('ValuePosting', FirstFailure(Reply).GetText('rule'), 'Same Code');
        // [WHEN] The rule is No Code
        DefaultDimension."Value Posting" := DefaultDimension."Value Posting"::"No Code";
        DefaultDimension."Dimension Value Code" := '';
        DefaultDimension.Modify();
        // [THEN] Keeping a value is refused and removing it is allowed
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"Cust. Ledger Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', EntryNo, DimensionTok, ValueBTok));
        Assert.AreEqual('ValuePosting', FirstFailure(Reply).GetText('rule'), 'No Code');
        Reply := Invoke(StrSubstNo('{"selection":[{"target":"Cust. Ledger Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"remove"}]}', EntryNo, DimensionTok));
        Assert.AreEqual('ok', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Removal allowed');
    end;

    /// <summary>AC4/AC7: the token is stable for the same input and changes when a row's set changes.</summary>
    [Test]
    procedure Scenario_AC04_TokenChangesWhenRowSetChanges()
    var
        GLEntry: Record "G/L Entry";
        Request: Text;
        First: Text;
        EntryNo: Integer;
    begin
        // [GIVEN] A preview of one entry
        Initialize(false);
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        Request := StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', EntryNo, DimensionTok, ValueBTok);
        First := Invoke(Request).GetText('previewToken');
        // [THEN] The same input gives the same token
        Assert.AreEqual(First, Invoke(Request).GetText('previewToken'), 'Stable token');
        // [WHEN] The row's set changes
        GLEntry.Get(EntryNo);
        GLEntry."Dimension Set ID" := DimensionSetFor(DimensionTok, ValueBTok, '', '');
        GLEntry.Modify(false);
        // [THEN] The token differs
        Assert.AreNotEqual(First, Invoke(Request).GetText('previewToken'), 'Token follows the set');
    end;

    /// <summary>AC5: nothing is written to ledger or document rows and too large selections are refused.</summary>
    [Test]
    procedure Scenario_AC05_NothingWrittenAndRowLimit()
    var
        GLEntry: Record "G/L Entry";
        Reply: JsonObject;
        EntryNo: Integer;
        SetBefore: Integer;
        EntriesBefore: Integer;
    begin
        // [GIVEN] Two entries
        Initialize(false);
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        SeedGLEntry(DocumentTok, ValueATok);
        GLEntry.Get(EntryNo);
        SetBefore := GLEntry."Dimension Set ID";
        EntriesBefore := GLEntry.Count();
        // [WHEN] Previewing both
        Reply := Invoke(StrSubstNo('{"selection":[{"documentNo":"%1"}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', DocumentTok, DimensionTok, ValueBTok));
        // [THEN] No ledger row changed
        AssertSuccess(Reply);
        GLEntry.Get(EntryNo);
        Assert.AreEqual(SetBefore, GLEntry."Dimension Set ID", 'Set unchanged');
        Assert.AreEqual(EntriesBefore, GLEntry.Count(), 'No entry added');
        // [WHEN] maxRows is 1
        Reply := Invoke(StrSubstNo('{"selection":[{"documentNo":"%1"}],"changes":[{"code":"%2","action":"remove"}],"maxRows":1}', DocumentTok, DimensionTok));
        // [THEN] The call is refused with the narrowing next step
        AssertRefusal(Reply, 'InvalidParameter');
        Assert.AreEqual('narrow the selection', Reply.GetText('nextStep'), 'Next step');
    end;

    /// <summary>AC1: invalid requests are refused with typed errors.</summary>
    [Test]
    procedure Scenario_AC01_InvalidRequestsAreRefused()
    begin
        Initialize(false);
        AssertRefusal(Invoke('{"changes":[{"code":"XDIMT","action":"remove"}]}'), 'MissingParameter');
        AssertRefusal(Invoke('{"selection":[{"documentNo":"X"}]}'), 'MissingParameter');
        AssertRefusal(Invoke('{"selection":"x","changes":[{"code":"XDIMT","action":"remove"}]}'), 'InvalidParameterFormat');
        AssertRefusal(Invoke('{"selection":[{"target":"Nope","entryNos":[1]}],"changes":[{"code":"XDIMT","action":"remove"}]}'), 'InvalidParameter');
        AssertRefusal(Invoke('{"selection":[{"target":"G/L Entry"}],"changes":[{"code":"XDIMT","action":"remove"}]}'), 'InvalidParameter');
        AssertRefusal(Invoke('{"selection":[{"documentNo":"X"}],"changes":[{"code":"XDIMT","action":"explode"}]}'), 'InvalidParameter');
        AssertRefusal(Invoke('{"selection":[{"documentNo":"X"}],"changes":[{"code":"XDIMT","action":"set"}]}'), 'InvalidParameter');
        AssertRefusal(Invoke('{"selection":[{"documentNo":"X"}],"changes":[{"code":"XDIMT","action":"remove"}],"maxRows":0}'), 'InvalidParameter');
    end;

    /// <summary>AC6: help carries description, parameters, response, examples and Icelandic keywords.</summary>
    [Test]
    procedure Scenario_AC06_HelpInEnglishAndIcelandic()
    var
        Impl: Codeunit "Dim Corr Preview Impl ori";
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
        Assert.AreEqual(2, Examples.Count(), 'Department change and project removal');
        Assert.IsTrue(StrPos(Impl.GetKeywords(), 'dimension correction preview') > 0, 'English keywords');
        Assert.IsTrue(StrPos(Impl.GetDescription(), 'Previews') > 0, 'English description');
        GlobalLanguage(1039);
        Assert.IsTrue(StrPos(Impl.GetKeywords(), 'forskoðun víddaleiðréttingar') > 0, 'Icelandic keywords: ' + Impl.GetKeywords());
        Assert.IsTrue(StrPos(Impl.GetDescription(), 'Forskoðar') > 0, 'Icelandic description');
        GlobalLanguage(SavedLanguage);
    end;

    /// <summary>AC6: the validation messages of the engine are translated when the language is Icelandic.</summary>
    [Test]
    procedure Scenario_AC06_ValidationMessageInIcelandic()
    var
        Engine: Codeunit "Dim Corr. Engine ori";
        Selection: JsonArray;
        Changes: JsonArray;
        Item: JsonObject;
        Keys: JsonArray;
        Result: JsonObject;
        Message: Text;
        EntryNo: Integer;
        SavedLanguage: Integer;
    begin
        Initialize(false);
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        Item.Add('target', 'G/L Entry');
        Keys.Add(Format(EntryNo));
        Item.Add('entryNos', Keys);
        Selection.Add(Item);
        Clear(Item);
        Item.Add('code', 'XNOPE');
        Item.Add('action', 'remove');
        Item.Add('value', '');
        Changes.Add(Item);
        SavedLanguage := GlobalLanguage();
        GlobalLanguage(1039);
        Assert.IsTrue(Engine.Preview(Selection, Changes, 5000, Result), 'Preview computed');
        Message := Result.GetArray('rows').GetObject(0).GetText('reason');
        GlobalLanguage(SavedLanguage);
        Assert.AreEqual('refused', Result.GetArray('rows').GetObject(0).GetText('status'), 'Refused in 1039');
        Assert.IsTrue(StrPos(Message, 'er ekki til') > 0, 'Icelandic failure: ' + Message);
        SetSetup(true, '[]');
    end;

    /// <summary>#13 AC3: a non-SUPER user with only the Dimensions read role and the base-application read role previews a document.</summary>
    [Test]
    procedure Scenario_Issue13_ReadRoleWithBaseReadRolePreviews()
    var
        LowerPermissions: Codeunit "Library - Lower Permissions";
        Reply: JsonObject;
        EntryNo: Integer;
    begin
        // [GIVEN] An invoice with XVA and one G/L entry of the same document with XVA
        Initialize(false);
        SeedSalesInvoice(DocumentTok, ValueATok, ValueATok, ValueATok);
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        // [WHEN] Previewing a removal as a user holding only BIFROST DIMRead ori, D365 READ and the test platform set
        LowerPermissions.SetExactPermissionSet('BIFROST DIMRead ori');
        LowerPermissions.AddPermissionSet('D365 READ');
        LowerPermissions.AddPermissionSet('Dim Setup Test ori');
        Reply := Invoke(StrSubstNo('{"selection":[{"documentNo":"%1"}],"changes":[{"code":"%2","action":"remove"}]}', DocumentTok, DimensionTok));
        LowerPermissions.SetOutsideO365Scope();
        // [THEN] The preview reads the header and the ledger entry through the engine's scoped permissions
        AssertSuccess(Reply);
        Assert.AreEqual('ok', RowStatus(Reply, 'Sales Invoice', 'No.', DocumentTok), 'Header');
        Assert.AreEqual('ok', RowStatus(Reply, 'G/L Entry', 'Entry No.', Format(EntryNo)), 'Entry with the header set');
    end;

    /// <summary>Issue 20 AC3: document verdicts, overlapping rows and tokens agree with the Run policy.</summary>
    [Test]
    procedure Scenario_Issue20_AC03_VerdictAndToken()
    var
        Preview: JsonObject;
        PartialPreview: JsonObject;
        ExplicitDefault: JsonObject;
        Row: JsonObject;
        Item: JsonToken;
        Body: Text;
        Engine: Codeunit "Dim Corr. Engine ori";
        Selection: JsonArray;
        Changes: JsonArray;
        Request: JsonObject;
    begin
        Initialize(false);
        SeedIssue20Document();
        Body := Issue20Body();
        Preview := Invoke('{' + Body + '}');
        Assert.IsTrue(Preview.GetBoolean('documentRefused'), 'Default whole document refusal');
        Assert.AreEqual('refused', Preview.GetArray('documents').GetObject(0).GetText('status'), 'Document verdict');
        Assert.AreEqual(2, Preview.GetArray('documents').GetObject(0).GetArray('refusedRows').Count(), 'Both refused siblings');
        foreach Item in Preview.GetArray('documents').GetObject(0).GetArray('refusedRows') do begin
            Row := Item.AsObject();
            Assert.AreNotEqual('', Row.GetText('table'), 'Table');
            Assert.IsTrue(Row.Contains('key'), 'Key');
            Assert.AreNotEqual('', Row.GetText('reason'), 'Reason');
        end;
        PartialPreview := Invoke('{' + Body + ',"allowPartial":true}');
        Assert.IsFalse(PartialPreview.GetBoolean('documentRefused'), 'Opt-in permits partial write');
        Assert.AreEqual('ok', PartialPreview.GetArray('documents').GetObject(0).GetText('status'), 'Opt-in document verdict');
        Assert.AreNotEqual(Preview.GetText('previewToken'), PartialPreview.GetText('previewToken'), 'Policy is in token');
        ExplicitDefault := Invoke('{' + Body + ',"allowPartial":false}');
        Assert.AreEqual(Preview.GetText('previewToken'), ExplicitDefault.GetText('previewToken'), 'Omitted equals false');
        Request.ReadFrom('{' + Body + '}');
        Selection := Request.GetArray('selection');
        Changes := Request.GetArray('changes');
        // The engine takes normalized changes, including an empty value for remove.
        Assert.IsTrue(Engine.Preview(Selection, Changes, 1000, Request), 'Engine preview');
        Assert.AreEqual(0, Engine.GetRunRows().Count(), 'No writable sibling escapes a refused document');
    end;

    /// <summary>Issue 20 AC5: Preview validates allowPartial with the shared strict boolean parser.</summary>
    [Test]
    procedure Scenario_Issue20_AC05_InvalidPartialType()
    begin
        Initialize(false);
        AssertRefusal(Invoke('{' + Issue20Body() + ',"allowPartial":"false"}'), 'InvalidParameterFormat');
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

    /// <summary>#21 AC1/AC5/AC7: both closed sides refuse with localized date, range, source and a recovery instruction.</summary>
    [Test]
    procedure Scenario_21_AC01_ClosedPeriodRefusesBothSides()
    var
        SavedGL: Record "General Ledger Setup";
        SavedUser: Record "User Setup";
        HadUser: Boolean;
        EntryNo: Integer;
        SavedLanguage: Integer;
        Language: Integer;
        Failure: JsonObject;
        Reply: JsonObject;
        Source: Text;
    begin
        Initialize(false);
        SavePeriod(SavedGL, SavedUser, HadUser);
        SetPeriod(0D, 0D, true);
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        SavedLanguage := GlobalLanguage();
        for Language := 1 to 2 do begin
            if Language = 1 then
                GlobalLanguage(1033)
            else
                GlobalLanguage(1039);
            Source := 'General Ledger Setup';
            if GlobalLanguage() = 1039 then
                Source := 'Uppsetning fjárhags';
            SetPeriod(20260116D, 20260131D, false);
            Reply := PreviewPeriodEntry(EntryNo);
            Failure := FirstFailure(Reply);
            Assert.AreEqual('PostingDateClosed', Failure.GetText('rule'), 'Before first allowed day');
            Assert.IsTrue(Failure.GetText('message').Contains(Format(20260115D)), 'Names posting date');
            Assert.IsTrue(Failure.GetText('message').Contains(Format(20260116D)), 'Names start');
            Assert.IsTrue(Failure.GetText('message').Contains(Format(20260131D)), 'Names end');
            Assert.IsTrue(Failure.GetText('message').Contains(Source), 'Names setup source');
            Assert.IsTrue(Failure.GetText('nextStep').Contains(Source), 'Recovery names source');
            SetPeriod(20260101D, 20260114D, false);
            Reply := PreviewPeriodEntry(EntryNo);
            Assert.AreEqual('refused', Reply.GetArray('rows').GetObject(0).GetText('status'), 'After last allowed day');
            Assert.AreEqual('PostingDateClosed', FirstFailure(Reply).GetText('rule'), 'After last allowed day rule');
        end;
        GlobalLanguage(SavedLanguage);
        RestorePeriod(SavedGL, SavedUser, HadUser);
    end;

    /// <summary>#21 AC2: user bounds override company bounds, including a single user bound with an open other side.</summary>
    [Test]
    procedure Scenario_21_AC02_UserRangeOverridesCompany()
    var
        SavedGL: Record "General Ledger Setup";
        SavedUser: Record "User Setup";
        HadUser: Boolean;
        EntryNo: Integer;
        SavedLanguage: Integer;
        Language: Integer;
        Reply: JsonObject;
        Source: Text;
    begin
        Initialize(false);
        SavePeriod(SavedGL, SavedUser, HadUser);
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        SavedLanguage := GlobalLanguage();
        for Language := 1 to 2 do begin
            if Language = 1 then
                GlobalLanguage(1033)
            else
                GlobalLanguage(1039);
            SetPeriod(20260201D, 20260228D, false);
            SetPeriod(20260101D, 20261231D, true);
            Reply := PreviewPeriodEntry(EntryNo);
            Assert.AreEqual('ok', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Wider user range');
            SetPeriod(20260101D, 20261231D, false);
            SetPeriod(20260116D, 20260131D, true);
            Reply := PreviewPeriodEntry(EntryNo);
            Assert.AreEqual('PostingDateClosed', FirstFailure(Reply).GetText('rule'), 'Narrower user range');
            Source := 'User Setup';
            if GlobalLanguage() = 1039 then
                Source := 'Uppsetning notanda';
            Assert.IsTrue(FirstFailure(Reply).GetText('message').Contains(Source), 'User source');
            SetPeriod(20260201D, 20260228D, false);
            SetPeriod(0D, 20260115D, true);
            Reply := PreviewPeriodEntry(EntryNo);
            Assert.AreEqual('ok', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Open user start does not inherit company start');
            SetPeriod(20260115D, 0D, true);
            Reply := PreviewPeriodEntry(EntryNo);
            Assert.AreEqual('ok', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Open user end does not inherit company end');
        end;
        GlobalLanguage(SavedLanguage);
        RestorePeriod(SavedGL, SavedUser, HadUser);
    end;

    /// <summary>#21 AC3: endpoints are inclusive, zero bounds and an empty row date remain open.</summary>
    [Test]
    procedure Scenario_21_AC03_OpenBoundsAndEndpointsAllowed()
    var
        SavedGL: Record "General Ledger Setup";
        SavedUser: Record "User Setup";
        GLEntry: Record "G/L Entry";
        HadUser: Boolean;
        EntryNo: Integer;
        Reply: JsonObject;
    begin
        Initialize(false);
        SavePeriod(SavedGL, SavedUser, HadUser);
        SetPeriod(0D, 0D, true);
        EntryNo := SeedGLEntry(DocumentTok, ValueATok);
        SetPeriod(20260115D, 20260115D, false);
        Reply := PreviewPeriodEntry(EntryNo);
        Assert.AreEqual('ok', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Both endpoints inclusive');
        SetPeriod(0D, 20260115D, false);
        Reply := PreviewPeriodEntry(EntryNo);
        Assert.AreEqual('ok', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Open first bound');
        SetPeriod(20260115D, 0D, false);
        Reply := PreviewPeriodEntry(EntryNo);
        Assert.AreEqual('ok', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Open last bound');
        SetPeriod(0D, 0D, false);
        Reply := PreviewPeriodEntry(EntryNo);
        Assert.AreEqual('ok', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Both bounds open');
        SetPeriod(20260201D, 20260228D, false);
        GLEntry.Get(EntryNo);
        GLEntry."Posting Date" := 0D;
        GLEntry.Modify(false);
        Reply := PreviewPeriodEntry(EntryNo);
        Assert.AreEqual('ok', Reply.GetArray('rows').GetObject(0).GetText('status'), 'Empty posting date is ignored');
        RestorePeriod(SavedGL, SavedUser, HadUser);
    end;

    local procedure PreviewPeriodEntry(EntryNo: Integer): JsonObject
    begin
        exit(InvokeInCurrentLanguage(Enum::"Message Type ori"::"Dimensions.Correction.Preview", StrSubstNo('{"selection":[{"target":"G/L Entry","entryNos":[%1]}],"changes":[{"code":"%2","action":"set","value":"%3"}]}', EntryNo, DimensionTok, ValueBTok)));
    end;

    local procedure FirstFailure(Reply: JsonObject): JsonObject
    begin
        AssertSuccess(Reply);
        exit(Reply.GetArray('rows').GetObject(0).GetArray('failures').GetObject(0));
    end;

    local procedure RowFor(Reply: JsonObject; TableName: Text; KeyField: Text; KeyValue: Text): JsonObject
    var
        Token: JsonToken;
        Item: JsonToken;
        KeyToken: JsonToken;
    begin
        foreach Item in Reply.GetArray('rows') do
            if Item.AsObject().GetText('table') = TableName then
                if Item.AsObject().GetObject('key').Get(KeyField, KeyToken) then
                    if KeyToken.AsValue().AsText() = KeyValue then
                        exit(Item.AsObject());
        Assert.Fail('Row not found: ' + TableName + ' ' + KeyValue);
        Clear(Token);
    end;

    local procedure RowStatus(Reply: JsonObject; TableName: Text; KeyField: Text; KeyValue: Text): Text
    begin
        exit(RowFor(Reply, TableName, KeyField, KeyValue).GetText('status'));
    end;

    local procedure RowReason(Reply: JsonObject; TableName: Text; KeyField: Text; KeyValue: Text): Text
    begin
        exit(RowFor(Reply, TableName, KeyField, KeyValue).GetText('reason'));
    end;

    /// <summary>#18: every problem of selection, changes and maxRows is answered at once.</summary>
    [Test]
    procedure Scenario_Issue18_MultipleErrorsAreCollected()
    var
        Reply: JsonObject;
    begin
        Initialize(false);
        Reply := Invoke('{"selection":[],"changes":[{"code":"XDIMT","action":"replace","value":"A"}]}');
        AssertCollected(Reply, 2);
        AssertCollectedError(Reply, 0, 'InvalidParameter', 'selection', '[]');
        AssertCollectedError(Reply, 1, 'InvalidParameter', 'changes[1].action', 'replace');
        Reply := Invoke('{"selection":"SR00090","changes":[{"code":"XDIMT","action":"remove"}],"maxRows":0}');
        AssertCollected(Reply, 2);
        AssertCollectedError(Reply, 0, 'InvalidParameterFormat', 'selection', 'SR00090');
        AssertCollectedError(Reply, 1, 'InvalidParameter', 'maxRows', '0');
        Reply := Invoke('{"selection":[{"documentNo":"X"}],"changes":[{"code":"XDIMT","action":"replace","value":"A"},{"action":"set","value":"B"}]}');
        AssertCollected(Reply, 2);
        AssertCollectedError(Reply, 0, 'InvalidParameter', 'changes[1].action', 'replace');
        AssertCollectedError(Reply, 1, 'InvalidParameter', 'changes[2].code', '');
    end;

    /// <summary>#18: an unknown selection target names the closest registry name, with an indexed path.</summary>
    [Test]
    procedure Scenario_Issue18_UnknownTargetSuggestsClosestName()
    var
        Reply: JsonObject;
    begin
        Initialize(false);
        Reply := Invoke('{"selection":[{"documentNo":"X"},{"target":"Sales Invoices","entryNos":[1]}],"changes":[{"code":"XDIMT","action":"remove"}]}');
        AssertRefusal(Reply, 'InvalidParameter');
        Assert.AreEqual('selection[2].target', Reply.GetText('parameter'), 'Indexed path: ' + Format(Reply));
        Assert.AreEqual('Sales Invoices', Reply.GetText('received'), 'Received: ' + Format(Reply));
        Assert.IsTrue(StrPos(Reply.GetText('error'), 'Did you mean "Sales Invoice"?') > 0, 'Suggestion: ' + Format(Reply));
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

    local procedure Initialize(RequireReason: Boolean)
    var
        Dimension: Record Dimension;
        DimensionValue: Record "Dimension Value";
        GLEntry: Record "G/L Entry";
        CustEntry: Record "Cust. Ledger Entry";
        InvoiceHeader: Record "Sales Invoice Header";
        InvoiceLine: Record "Sales Invoice Line";
        DefaultDimension: Record "Default Dimension";
        Combination: Record "Dimension Combination";
    begin
        GLEntry.SetFilter("Document No.", 'XDIMT*');
        GLEntry.DeleteAll(false);
        CustEntry.SetFilter("Document No.", 'XDIMT*');
        CustEntry.DeleteAll(false);
        InvoiceHeader.SetFilter("No.", 'XDIMT*');
        InvoiceHeader.DeleteAll(false);
        InvoiceLine.SetFilter("Document No.", 'XDIMT*');
        InvoiceLine.DeleteAll(false);
        DefaultDimension.SetRange("Table ID", 18);
        DefaultDimension.SetRange("No.", CustomerTok);
        DefaultDimension.DeleteAll(false);
        Combination.SetRange("Dimension 1 Code", DimensionTok);
        Combination.DeleteAll(false);
        SetSetup(RequireReason, '[]');
        InsertDimension(DimensionTok);
        InsertDimension(OtherDimensionTok);
        InsertValue(DimensionTok, ValueATok, false);
        InsertValue(DimensionTok, ValueBTok, false);
        InsertValue(DimensionTok, ValueHeadingTok, true);
        InsertValue(OtherDimensionTok, OtherValueTok, false);
        Dimension.Get(DimensionTok);
        Dimension.Blocked := false;
        Dimension.Modify();
        DimensionValue.Get(DimensionTok, ValueBTok);
        DimensionValue.Blocked := false;
        DimensionValue.Modify();
    end;

    local procedure SetSetup(RequireReason: Boolean; BlockedList: Text)
    var
        Dispatcher: Codeunit "Dispatcher ori";
        Request: BigText;
        Response: BigText;
        Reply: JsonObject;
        ResponseType: Text[100];
        TextResponse: Text;
        RequireText: Text;
    begin
        if RequireReason then
            RequireText := 'true'
        else
            RequireText := 'false';
        Request.AddText(StrSubstNo('{"requireReason":%1,"blockedDimensions":%2}', RequireText, BlockedList));
        Dispatcher.Execute(Enum::"Message Type ori"::"Dimensions.Setup.Set", Enum::"Message Version ori"::"1.0", '', 'XDIMTST', 'application/json', Request, Response, ResponseType, true);
        Response.GetSubText(TextResponse, 1);
        Reply.ReadFrom(TextResponse);
        Assert.AreEqual('Success', Reply.GetText('status'), 'Setup set: ' + TextResponse);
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

    local procedure SeedGLEntry(DocumentNo: Text; ValueCode: Text): Integer
    begin
        exit(SeedGLEntryTwo(DocumentNo, ValueCode, ''));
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

    local procedure SeedCustEntry(ValueCode: Text): Integer
    var
        CustEntry: Record "Cust. Ledger Entry";
    begin
        CustEntry.Init();
        if CustEntry.FindLast() then
            CustEntry."Entry No." += 1
        else
            CustEntry."Entry No." := 1;
        CustEntry."Document No." := CopyStr(DocumentTok, 1, MaxStrLen(CustEntry."Document No."));
        CustEntry."Customer No." := CopyStr(CustomerTok, 1, MaxStrLen(CustEntry."Customer No."));
        CustEntry."Posting Date" := 20260115D;
        CustEntry."Dimension Set ID" := DimensionSetFor(DimensionTok, ValueCode, '', '');
        CustEntry.Insert(false);
        exit(CustEntry."Entry No.");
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

    local procedure Invoke(Body: Text) Reply: JsonObject
    var
        Dispatcher: Codeunit "Dispatcher ori";
        Request: BigText;
        Response: BigText;
        ResponseType: Text[100];
        TextResponse: Text;
    begin
        Request.AddText(Body);
        Dispatcher.Execute(Enum::"Message Type ori"::"Dimensions.Correction.Preview", Enum::"Message Version ori"::"1.0", '', 'XDIMTST', 'application/json', Request, Response, ResponseType, true);
        Response.GetSubText(TextResponse, 1);
        Assert.IsTrue(Reply.ReadFrom(TextResponse), 'Structured dispatch response');
    end;

    local procedure AssertSuccess(Reply: JsonObject)
    begin
        Assert.AreEqual('Success', Reply.GetText('status'), 'Preview succeeded: ' + Format(Reply));
    end;

    local procedure AssertRefusal(Reply: JsonObject; ExpectedCode: Text)
    begin
        Assert.AreEqual('Error', Reply.GetText('status'), 'Refusal: ' + Format(Reply));
        Assert.AreEqual(ExpectedCode, Reply.GetText('code'), 'Typed code: ' + Format(Reply));
        Assert.IsTrue(Reply.GetText('nextStep') <> '', 'Actionable next step');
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
