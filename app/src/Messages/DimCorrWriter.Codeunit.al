namespace Origo.Bifrost.Dimensions;

using Microsoft.Assembly.History;
using Microsoft.Bank.Ledger;
using Microsoft.Finance.Analysis;
using Microsoft.Finance.Dimension;
using Microsoft.Finance.GeneralLedger.Ledger;
using Microsoft.Finance.GeneralLedger.Setup;
using Microsoft.FixedAssets.Insurance;
using Microsoft.FixedAssets.Ledger;
using Microsoft.FixedAssets.Maintenance;
using Microsoft.Inventory.Counting.Journal;
using Microsoft.Inventory.Ledger;
using Microsoft.Inventory.Transfer;
using Microsoft.Manufacturing.Capacity;
using Microsoft.Manufacturing.Document;
using Microsoft.Projects.Project.Ledger;
using Microsoft.Projects.Project.WIP;
using Microsoft.Projects.Resources.Ledger;
using Microsoft.Purchases.History;
using Microsoft.Purchases.Payables;
using Microsoft.Sales.FinanceCharge;
using Microsoft.Sales.History;
using Microsoft.Sales.Receivables;
using Microsoft.Sales.Reminder;

/// <summary>
/// Writes a dimension correction: for every ok row of the preview it sets the new Dimension Set ID, the Global and Shortcut
/// Dimension code fields derived from it, and one log line; then it updates the analysis views that include the changed
/// dimensions when a G/L Entry was touched. It never changes an amount, account, date or document number. Any error stops
/// the run; the caller rolls the whole correction back.
/// </summary>
codeunit 10076514 "Dim Corr. Writer ori"
{
    Access = Internal;
    Permissions = tabledata "Dimension Correction ori" = rim,
                  tabledata "Dim. Correction Line ori" = rim,
                  tabledata "Dimension Set Entry" = r,
                  tabledata "General Ledger Setup" = r,
                  tabledata "Analysis View" = rm,
                  tabledata "Analysis View Entry" = rimd,
                  tabledata "Analysis View Budget Entry" = rimd,
                  tabledata "Analysis View Filter" = r,
                  tabledata "G/L Entry" = rm,
                  tabledata "Cust. Ledger Entry" = rm,
                  tabledata "Vendor Ledger Entry" = rm,
                  tabledata "Bank Account Ledger Entry" = rm,
                  tabledata "Item Ledger Entry" = rm,
                  tabledata "Value Entry" = rm,
                  tabledata "FA Ledger Entry" = rm,
                  tabledata "Maintenance Ledger Entry" = rm,
                  tabledata "Ins. Coverage Ledger Entry" = rm,
                  tabledata "Capacity Ledger Entry" = rm,
                  tabledata "Res. Ledger Entry" = rm,
                  tabledata "Job Ledger Entry" = rm,
                  tabledata "Job WIP Entry" = rm,
                  tabledata "Job WIP G/L Entry" = rm,
                  tabledata 5907 = rm,
                  tabledata 5908 = rm,
                  tabledata "Phys. Inventory Ledger Entry" = rm,
                  tabledata "Sales Shipment Header" = rm,
                  tabledata "Sales Shipment Line" = rm,
                  tabledata "Sales Invoice Header" = rm,
                  tabledata "Sales Invoice Line" = rm,
                  tabledata "Sales Cr.Memo Header" = rm,
                  tabledata "Sales Cr.Memo Line" = rm,
                  tabledata "Return Receipt Header" = rm,
                  tabledata "Return Receipt Line" = rm,
                  tabledata "Purch. Rcpt. Header" = rm,
                  tabledata "Purch. Rcpt. Line" = rm,
                  tabledata "Purch. Inv. Header" = rm,
                  tabledata "Purch. Inv. Line" = rm,
                  tabledata "Purch. Cr. Memo Hdr." = rm,
                  tabledata "Purch. Cr. Memo Line" = rm,
                  tabledata "Return Shipment Header" = rm,
                  tabledata "Return Shipment Line" = rm,
                  tabledata "Transfer Shipment Header" = rm,
                  tabledata "Transfer Shipment Line" = rm,
                  tabledata "Transfer Receipt Header" = rm,
                  tabledata "Transfer Receipt Line" = rm,
                  tabledata 5990 = rm,
                  tabledata 5991 = rm,
                  tabledata 5992 = rm,
                  tabledata 5993 = rm,
                  tabledata 5994 = rm,
                  tabledata 5995 = rm,
                  tabledata "Issued Reminder Header" = rm,
                  tabledata "Issued Reminder Line" = rm,
                  tabledata "Issued Fin. Charge Memo Header" = rm,
                  tabledata "Issued Fin. Charge Memo Line" = rm,
                  tabledata "Posted Assembly Header" = rm,
                  tabledata "Posted Assembly Line" = rm,
                  tabledata "Production Order" = rm,
                  tabledata "Prod. Order Line" = rm;

    var
        Registry: Codeunit "Dim Target Registry ori";
        CorrectionNo: Integer;
        StartLineNo: Integer;
        BatchMode: Boolean;
        FinishMode: Boolean;
        TouchedLedger: Boolean;
        RowCount: Integer;
        Reason: Text[250];
        Source: Text[250];
        RunRows: JsonArray;
        ChangedCodes: List of [Text];
        TouchedTables: Dictionary of [Text, Integer];
        TableNames: List of [Text];
        ViewCodes: List of [Text];
        RowMissingErr: Label 'The record %1 %2 no longer exists.', Comment = '%1 = table, %2 = key; is-IS=Færslan %1 %2 er ekki lengur til.';
        RowFailedErr: Label 'The correction failed on %1 %2: %3', Comment = '%1 = table, %2 = key, %3 = the error; is-IS=Leiðréttingin mistókst á %1 %2: %3';

    /// <summary>Supplies the rows to write and the dimension codes the changes touch.</summary>
    /// <param name="NewRows">The ok rows from the engine: {tableNo, table, systemId, key, oldSetId, newSetId}.</param>
    /// <param name="NewChangedCodes">The dimension codes the changes touch.</param>
    /// <param name="NewRowCount">The number of rows, for the log.</param>
    /// <param name="NewReason">The reason, for the log.</param>
    /// <param name="NewSource">The message type and invocation source, for the log.</param>
    procedure Setup(NewRows: JsonArray; NewChangedCodes: List of [Text]; NewRowCount: Integer; NewReason: Text[250]; NewSource: Text[250])
    begin
        RunRows := NewRows;
        ChangedCodes := NewChangedCodes;
        RowCount := NewRowCount;
        Reason := NewReason;
        Source := NewSource;
    end;

    /// <summary>Makes the next run write one batch into an existing Running correction: it commits nothing itself, adds only this batch's rows and log lines and leaves the status alone.</summary>
    /// <param name="NewCorrectionNo">The correction log entry the batch belongs to.</param>
    /// <param name="NewStartLineNo">The log line number the batch continues from.</param>
    procedure SetupBatch(NewCorrectionNo: Integer; NewStartLineNo: Integer)
    begin
        BatchMode := true;
        FinishMode := false;
        CorrectionNo := NewCorrectionNo;
        StartLineNo := NewStartLineNo;
        Clear(TouchedTables);
        Clear(TableNames);
    end;

    /// <summary>Makes the next run finish a background correction: it updates the analysis views when a G/L Entry was corrected and sets the status Completed.</summary>
    /// <param name="NewCorrectionNo">The correction log entry to complete.</param>
    /// <param name="GLEntryCorrected">True when any batch corrected a G/L Entry.</param>
    procedure SetupFinish(NewCorrectionNo: Integer; GLEntryCorrected: Boolean)
    begin
        FinishMode := true;
        BatchMode := false;
        CorrectionNo := NewCorrectionNo;
        TouchedLedger := GLEntryCorrected;
    end;

    /// <summary>An empty row list, for the finishing run of a background correction.</summary>
    /// <returns>An empty array.</returns>
    procedure EmptyRows() Rows: JsonArray
    begin
    end;

    /// <summary>The entry number of the correction log record the run created.</summary>
    /// <returns>The correction number.</returns>
    procedure GetCorrectionNo(): Integer
    begin
        exit(CorrectionNo);
    end;

    trigger OnRun()
    var
        Correction: Record "Dimension Correction ori";
        Item: JsonToken;
        Row: JsonObject;
        LineNo: Integer;
        ErrorText: Text;
    begin
        if FinishMode then begin
            Correction.Get(CorrectionNo);
            if TouchedLedger then
                UpdateAnalysisViews();
            Correction.Status := Correction.Status::Completed;
            Correction.Modify(false);
            exit;
        end;
        if BatchMode then
            LineNo := StartLineNo
        else begin
            Correction.Init();
            Correction.Status := Correction.Status::Running;
            Correction."User ID" := CopyStr(UserId(), 1, MaxStrLen(Correction."User ID"));
            Correction."Created At" := CurrentDateTime();
            Correction.Reason := Reason;
            Correction.Source := Source;
            Correction."Row Count" := RowCount;
            Correction.Insert(false);
            CorrectionNo := Correction."Entry No.";
        end;
        foreach Item in RunRows do begin
            Row := Item.AsObject();
            LineNo += 10000;
            ErrorText := '';
            OnBeforeWriteRow(Row.GetText('table'), Row.GetText('key'), ErrorText);
            if ErrorText <> '' then
                Error(RowFailedErr, Row.GetText('table'), Row.GetText('key'), ErrorText);
            WriteRow(Row, LineNo);
            Bump(Row.GetText('table'));
        end;
        if BatchMode then
            exit;
        if TouchedTables.ContainsKey('G/L Entry') then
            UpdateAnalysisViews();
        Correction.Status := Correction.Status::Completed;
        Correction.Modify(false);
    end;

    /// <summary>The names of the tables written, in the order they were first touched.</summary>
    /// <returns>The registry names; document lines carry the name plus Line.</returns>
    procedure GetTableNames(): List of [Text]
    begin
        exit(TableNames);
    end;

    /// <summary>The number of rows written to a table.</summary>
    /// <param name="TableName">A name from GetTableNames.</param>
    /// <returns>The row count.</returns>
    procedure GetTableCount(TableName: Text): Integer
    begin
        exit(TouchedTables.Get(TableName));
    end;

    /// <summary>The codes of the analysis views that were updated.</summary>
    /// <returns>The analysis view codes.</returns>
    procedure GetViewCodes(): List of [Text]
    begin
        exit(ViewCodes);
    end;

    local procedure Bump(TableName: Text)
    begin
        if not TouchedTables.ContainsKey(TableName) then begin
            TableNames.Add(TableName);
            TouchedTables.Add(TableName, 0);
        end;
        TouchedTables.Set(TableName, TouchedTables.Get(TableName) + 1);
    end;

    local procedure WriteRow(Row: JsonObject; LineNo: Integer)
    var
        Line: Record "Dim. Correction Line ori";
        RecRef: RecordRef;
        SystemId: Guid;
        NewSetId: Integer;
    begin
        Evaluate(SystemId, Row.GetText('systemId'), 9);
        RecRef.Open(Row.GetInteger('tableNo'));
        if not RecRef.GetBySystemId(SystemId) then
            Error(RowMissingErr, Row.GetText('table'), Row.GetText('key'));
        NewSetId := Row.GetInteger('newSetId');
        SetFieldValue(RecRef, 'Dimension Set ID', Format(NewSetId));
        SetDimensionCodes(RecRef, NewSetId);
        RecRef.Modify(false);
        Line.Init();
        Line."Correction No." := CorrectionNo;
        Line."Line No." := LineNo;
        Line."Table No." := Row.GetInteger('tableNo');
        Line."Record SystemId" := SystemId;
        Line."Key Text" := CopyStr(Row.GetText('key'), 1, MaxStrLen(Line."Key Text"));
        Line."Old Dimension Set ID" := Row.GetInteger('oldSetId');
        Line."New Dimension Set ID" := NewSetId;
        Line.Insert(false);
        RecRef.Close();
    end;

    local procedure SetDimensionCodes(var RecRef: RecordRef; NewSetId: Integer)
    var
        GeneralLedgerSetup: Record "General Ledger Setup";
        SetEntry: Record "Dimension Set Entry";
        SetupRef: RecordRef;
        FieldNames: List of [Text];
        FieldName: Text;
        DimensionCode: Text;
        NewValue: Text;
    begin
        Registry.DimensionCodeFields(RecRef.Number(), FieldNames);
        if FieldNames.Count() = 0 then
            exit;
        GeneralLedgerSetup.Get();
        SetupRef.GetTable(GeneralLedgerSetup);
        foreach FieldName in FieldNames do begin
            DimensionCode := Format(SetupRef.Field(FieldNumber(SetupRef, FieldName)).Value());
            NewValue := '';
            if DimensionCode <> '' then
                if SetEntry.Get(NewSetId, CopyStr(DimensionCode, 1, MaxStrLen(SetEntry."Dimension Code"))) then
                    NewValue := SetEntry."Dimension Value Code";
            SetFieldValue(RecRef, FieldName, NewValue);
        end;
    end;

    local procedure SetFieldValue(var RecRef: RecordRef; FieldName: Text; NewValue: Text)
    var
        FieldRef: FieldRef;
        Number: Integer;
    begin
        Number := FieldNumber(RecRef, FieldName);
        if Number = 0 then
            exit;
        FieldRef := RecRef.Field(Number);
        if FieldRef.Class() <> FieldClass::Normal then
            exit;
        if FieldRef.Type() = FieldType::Integer then
            FieldRef.Value := EvaluateInteger(NewValue)
        else
            FieldRef.Value := CopyStr(NewValue, 1, FieldRef.Length());
    end;

    local procedure EvaluateInteger(Value: Text) Result: Integer
    begin
        Evaluate(Result, Value);
    end;

    local procedure FieldNumber(var RecRef: RecordRef; FieldName: Text): Integer
    var
        Index: Integer;
    begin
        for Index := 1 to RecRef.FieldCount() do
            if RecRef.FieldIndex(Index).Name() = FieldName then
                exit(RecRef.FieldIndex(Index).Number());
        exit(0);
    end;

    local procedure UpdateAnalysisViews()
    var
        AnalysisView: Record "Analysis View";
        UpdateAnalysisView: Codeunit "Update Analysis View";
    begin
        AnalysisView.SetRange("Account Source", AnalysisView."Account Source"::"G/L Account");
        AnalysisView.SetRange(Blocked, false);
        if AnalysisView.FindSet() then
            repeat
                if ViewIncludesChangedDimension(AnalysisView) then begin
                    AnalysisView.AnalysisViewReset();
                    UpdateAnalysisView.Update(AnalysisView, 2, false);
                    ViewCodes.Add(AnalysisView.Code);
                end;
            until AnalysisView.Next() = 0;
    end;

    local procedure ViewIncludesChangedDimension(AnalysisView: Record "Analysis View"): Boolean
    begin
        exit(ChangedCodes.Contains(AnalysisView."Dimension 1 Code") or ChangedCodes.Contains(AnalysisView."Dimension 2 Code") or
             ChangedCodes.Contains(AnalysisView."Dimension 3 Code") or ChangedCodes.Contains(AnalysisView."Dimension 4 Code"));
    end;

    /// <summary>Lets a test make the run fail on a row, to prove the rollback. Set ErrorText to fail.</summary>
    /// <param name="TableName">The registry name of the row's table.</param>
    /// <param name="KeyText">The row's key as JSON text.</param>
    /// <param name="ErrorText">Set to a text to stop the run with that error.</param>
    [IntegrationEvent(false, false)]
    procedure OnBeforeWriteRow(TableName: Text; KeyText: Text; var ErrorText: Text)
    begin
    end;
}
