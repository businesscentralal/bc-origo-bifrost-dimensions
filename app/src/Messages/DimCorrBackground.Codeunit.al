namespace Origo.Bifrost.Dimensions;

/// <summary>
/// Runs a dimension correction in the background. It reads the stored request of a Running correction, recomputes the preview,
/// refuses it when the previewToken no longer matches, and writes the rows in batches. Each batch is committed together with its
/// own log lines, so a failure leaves the earlier batches logged and Undo exact. On any error the correction is Failed and the error is recorded.
/// </summary>
codeunit 10076520 "Dim Corr Background ori"
{
    Access = Internal;
    TableNo = "Dimension Correction ori";
    Permissions = tabledata "Dimension Correction ori" = rm,
                  tabledata "Dim. Correction Line ori" = r;

    var
        DocumentRefusedLbl: Label 'A document is refused. Nothing was written. Fix the refused rows, or submit a new request with allowPartial: true. Refused rows: %1', Comment = '%1 = document verdicts; is-IS=Skjali er hafnað. Ekkert var skrifað. Lagaðu línurnar sem var hafnað eða sendu nýja beiðni með allowPartial: true. Línur sem var hafnað: %1';
        StaleLbl: Label 'The rows changed after the correction was queued: the preview token no longer matches. Nothing further was written.', Comment = 'is-IS=Línurnar breyttust eftir að leiðréttingin var sett í bið: forskoðunarlykillinn passar ekki lengur. Engu var skrifað til viðbótar.';
        MissingKeysLbl: Label 'Selected rows no longer exist. Nothing was written. Missing keys: %1', Comment = '%1 = comma separated table names and keys; is-IS=Valdar línur eru ekki lengur til. Ekkert var skrifað. Lyklar sem vantar: %1';
        TooManyLbl: Label 'The selection has more than %1 rows.', Comment = '%1 = rows; is-IS=Valið inniheldur fleiri en %1 línur.';
        BatchFailedLbl: Label 'The background correction stopped in batch %1: %2', Comment = '%1 = batch number, %2 = the error; is-IS=Bakgrunnsleiðréttingin stöðvaðist í lotu %1: %2';
        RequestMissingLbl: Label 'The stored request of the correction is missing.', Comment = 'is-IS=Vistuð beiðni leiðréttingarinnar vantar.';

    trigger OnRun()
    begin
        Process(Rec."Entry No.", DefaultBatchSize());
    end;

    /// <summary>The number of rows written and committed together in one batch.</summary>
    /// <returns>The default batch size.</returns>
    procedure DefaultBatchSize(): Integer
    begin
        exit(500);
    end;

    /// <summary>Writes a Running correction in batches and completes it, or fails it and records the error.</summary>
    /// <param name="CorrectionNo">The entry number of a correction with status Running.</param>
    /// <param name="BatchSize">The number of rows per batch.</param>
    /// <returns>True when the correction was completed.</returns>
    procedure Process(CorrectionNo: Integer; BatchSize: Integer): Boolean
    var
        Correction: Record "Dimension Correction ori";
        Engine: Codeunit "Dim Corr. Engine ori";
        Selection: JsonArray;
        Changes: JsonArray;
        Preview: JsonObject;
        Rows: JsonArray;
        Batch: JsonArray;
        Item: JsonToken;
        StoredToken: Text;
        GLEntryCorrected: Boolean;
        LineOffset: Integer;
        BatchNo: Integer;
        AllowPartial: Boolean;
        RefusedDetails: Text;
    begin
        if not Correction.Get(CorrectionNo) then
            exit(false);
        if Correction.Status <> Correction.Status::Running then
            exit(false);
        if BatchSize < 1 then
            BatchSize := DefaultBatchSize();
        if not ReadRequest(Correction, Selection, Changes, StoredToken, AllowPartial) then begin
            MarkFailed(CorrectionNo, RequestMissingLbl);
            exit(false);
        end;
        Engine.SetAllowPartial(AllowPartial);
        if not Engine.Preview(Selection, Changes, 100000, Preview) then begin
            MarkFailed(CorrectionNo, StrSubstNo(TooManyLbl, 100000));
            exit(false);
        end;
        if Engine.GetMissingKeys().Count() > 0 then begin
            MarkFailed(CorrectionNo, StrSubstNo(MissingKeysLbl, JoinTexts(Engine.GetMissingKeys())));
            exit(false);
        end;
        if Preview.GetText('previewToken') <> StoredToken then begin
            MarkFailed(CorrectionNo, StaleLbl);
            exit(false);
        end;
        if Preview.GetBoolean('documentRefused') then begin
            Preview.GetArray('documents').WriteTo(RefusedDetails);
            MarkFailed(CorrectionNo, StrSubstNo(DocumentRefusedLbl, RefusedDetails));
            exit(false);
        end;
        LineOffset := 0;
        Rows := Engine.GetRunRows();
        foreach Item in Rows do begin
            Batch.Add(Item);
            if Batch.Count() >= BatchSize then begin
                BatchNo += 1;
                if not WriteBatch(CorrectionNo, Batch, Engine.GetChangedCodes(), LineOffset, BatchNo, GLEntryCorrected) then
                    exit(false);
                LineOffset += Batch.Count() * 10000;
                Clear(Batch);
            end;
        end;
        if Batch.Count() > 0 then begin
            BatchNo += 1;
            if not WriteBatch(CorrectionNo, Batch, Engine.GetChangedCodes(), LineOffset, BatchNo, GLEntryCorrected) then
                exit(false);
        end;
        exit(Finish(CorrectionNo, Engine.GetChangedCodes(), GLEntryCorrected));
    end;

    /// <summary>Marks a Running correction as Failed and records the error. Used by the task failure handler.</summary>
    /// <param name="CorrectionNo">The correction log entry.</param>
    /// <param name="ErrorText">The error to record.</param>
    procedure MarkFailed(CorrectionNo: Integer; ErrorText: Text)
    var
        Correction: Record "Dimension Correction ori";
    begin
        if not Correction.Get(CorrectionNo) then
            exit;
        Correction.Status := Correction.Status::Failed;
        Correction.Error := CopyStr(ErrorText, 1, MaxStrLen(Correction.Error));
        Correction.Modify(false);
        Commit();
    end;

    local procedure JoinTexts(Texts: List of [Text]): Text
    var
        Joined: TextBuilder;
        Item: Text;
    begin
        foreach Item in Texts do begin
            if Joined.Length() > 0 then
                Joined.Append(', ');
            Joined.Append(Item);
        end;
        exit(Joined.ToText());
    end;

    local procedure WriteBatch(CorrectionNo: Integer; Batch: JsonArray; ChangedCodes: List of [Text]; LineOffset: Integer; BatchNo: Integer; var GLEntryCorrected: Boolean): Boolean
    var
        Writer: Codeunit "Dim Corr. Writer ori";
    begin
        Commit();
        Writer.Setup(Batch, ChangedCodes, Batch.Count(), '', '');
        Writer.SetupBatch(CorrectionNo, LineOffset);
        if not Writer.Run() then begin
            MarkFailed(CorrectionNo, StrSubstNo(BatchFailedLbl, BatchNo, GetLastErrorText()));
            exit(false);
        end;
        if Writer.GetTableNames().Contains('G/L Entry') then
            GLEntryCorrected := true;
        Commit();
        exit(true);
    end;

    local procedure Finish(CorrectionNo: Integer; ChangedCodes: List of [Text]; GLEntryCorrected: Boolean): Boolean
    var
        Writer: Codeunit "Dim Corr. Writer ori";
    begin
        Writer.Setup(Writer.EmptyRows(), ChangedCodes, 0, '', '');
        Writer.SetupFinish(CorrectionNo, GLEntryCorrected);
        if not Writer.Run() then begin
            MarkFailed(CorrectionNo, GetLastErrorText());
            exit(false);
        end;
        Commit();
        exit(true);
    end;

    local procedure ReadRequest(var Correction: Record "Dimension Correction ori"; var Selection: JsonArray; var Changes: JsonArray; var Token: Text; var AllowPartial: Boolean): Boolean
    var
        Request: JsonObject;
        Value: JsonToken;
        Stream: InStream;
    begin
        Correction.CalcFields(Request);
        if not Correction.Request.HasValue() then
            exit(false);
        Correction.Request.CreateInStream(Stream, TextEncoding::UTF8);
        if not Request.ReadFrom(Stream) then
            exit(false);
        if not Request.Get('selection', Value) then
            exit(false);
        Selection := Value.AsArray();
        if not Request.Get('changes', Value) then
            exit(false);
        Changes := Value.AsArray();
        if Request.Contains('allowPartial') then
            AllowPartial := Request.GetBoolean('allowPartial');
        Token := Request.GetText('previewToken');
        exit(true);
    end;
}
