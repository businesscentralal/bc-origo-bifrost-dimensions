namespace Origo.Bifrost.Dimensions;

using Microsoft.Finance.Dimension;
using Origo.Bifrost;

/// <summary>
/// Dimensions.Correction.Get: reads the correction log. Without correctionNo it lists corrections, newest first, with filters;
/// with correctionNo it returns the header, the row counts per table and, with includeLines, the lines with old and new dimensions.
/// </summary>
codeunit 10076521 "Dim Correction Get Impl ori" implements "Msg Interface ori", "Msg Discovery ori", "Msg Contract ori"
{
    Access = Internal;
    Permissions = tabledata "Dimension Correction ori" = r,
                  tabledata "Dim. Correction Line ori" = r,
                  tabledata "Dimension Set Entry" = r;

    var
        Registry: Codeunit "Dim Target Registry ori";
        DescriptionLbl: Label 'Lists dimension corrections from the correction log, or returns one correction with its row counts per table and, on request, its lines with the old and new dimensions.', MaxLength = 250, Comment = 'is-IS=Listar víddaleiðréttingar úr leiðréttingarskránni, eða skilar einni leiðréttingu með fjölda lína eftir töflum og, sé þess óskað, línunum með gömlu og nýju víddunum.';
        KeywordsLbl: Label 'dimension correction log, correction status, background correction, running correction, correction lines, old and new dimensions, who changed dimensions', Comment = 'is-IS=leiðréttingarskrá víddaleiðréttinga, staða leiðréttingar, bakgrunnsleiðrétting, leiðrétting í keyrslu, línur leiðréttingar, gamlar og nýjar víddir, hver breytti víddum';
        NotesLbl: Label 'Submit to POST /queues. Read-only: nothing is written. Without correctionNo the list is newest first and honours status (Running, Completed, Failed or Undone), userId, from and to (YYYY-MM-DD, on the day the correction was created) and maxRows (1 to 1000, default 100); truncated is true when more matching corrections exist. With correctionNo the response has the header, the row counts per table and, with includeLines, up to maxRows lines (default 100, 1 to 1000) with oldDimensions and newDimensions as {code,value} lists; linesTruncated is true when the correction has more lines. Use it to follow a background run: Running changes to Completed or Failed, and a Failed correction carries the error while its completed batches stay logged.', Comment = 'is-IS=Sendist á POST /queues. Aðeins lestur: engu er skrifað. Án correctionNo er listinn nýjasta fyrst og tekur mið af status (Running, Completed, Failed eða Undone), userId, from og to (ÁÁÁÁ-MM-DD, á deginum sem leiðréttingin var stofnuð) og maxRows (1 til 1000, sjálfgefið 100); truncated er true þegar fleiri leiðréttingar passa. Með correctionNo inniheldur svarið haus, fjölda lína eftir töflum og, með includeLines, allt að maxRows línur (sjálfgefið 100, 1 til 1000) með oldDimensions og newDimensions sem {code,value} lista; linesTruncated er true þegar leiðréttingin hefur fleiri línur. Notaðu það til að fylgjast með bakgrunnskeyrslu: Running verður Completed eða Failed, og Failed leiðrétting ber villuna en lotur sem er lokið haldast skráðar.';
        FormatLbl: Label 'The parameter %1 has the wrong type or value.', Comment = '%1 = parameter; is-IS=Færibreytan %1 er af röngu tagi eða með röngu gildi.';
        FormatNextLbl: Label 'Send correctionNo and maxRows as whole numbers, status and userId as text, from and to as YYYY-MM-DD and includeLines as true or false.', Comment = 'is-IS=Sendu correctionNo og maxRows sem heiltölur, status og userId sem texta, from og to sem ÁÁÁÁ-MM-DD og includeLines sem true eða false.';
        MaxRowsExpectedLbl: Label 'a whole number from 1 to 1000', Comment = 'is-IS=heiltala frá 1 til 1000';
        MaxRowsLbl: Label 'maxRows must be a whole number from 1 to 1000.', Comment = 'is-IS=maxRows verður að vera heiltala frá 1 til 1000.';
        MaxRowsNextLbl: Label 'Send maxRows between 1 and 1000, or omit it for 100.', Comment = 'is-IS=Sendu maxRows á bilinu 1 til 1000, eða slepptu því fyrir 100.';
        StatusLbl: Label 'Unknown status "%1". The valid statuses are Running, Completed, Failed and Undone.', Comment = '%1 = status; is-IS=Óþekkt staða "%1". Gildar stöður eru Running, Completed, Failed og Undone.';
        StatusNextLbl: Label 'Send one of Running, Completed, Failed or Undone, or omit status.', Comment = 'is-IS=Sendu eitt af Running, Completed, Failed eða Undone, eða slepptu status.';
        RangeLbl: Label 'from is after to.', Comment = 'is-IS=from er á eftir to.';
        RangeNextLbl: Label 'Send from on or before to.', Comment = 'is-IS=Sendu from sama dag og to eða fyrr.';
        NotFoundLbl: Label 'Correction %1 does not exist.', Comment = '%1 = correction no.; is-IS=Leiðrétting %1 er ekki til.';
        NotFoundNextLbl: Label 'List the corrections without correctionNo to find a valid number.', Comment = 'is-IS=Listaðu leiðréttingar án correctionNo til að finna gilt númer.';
        MaxRows: Integer;

    /// <summary>Reports availability for users who may read the correction log.</summary>
    /// <returns>True when the user has the required permission.</returns>
    procedure IsEnabled(): Boolean
    var
        Correction: Record "Dimension Correction ori";
    begin
        exit(Correction.ReadPermission());
    end;

    /// <summary>No Foundation record filter is used.</summary>
    /// <returns>Zero.</returns>
    procedure GetFilterTableNo(): Integer
    begin
        exit(0);
    end;

    /// <summary>Returns localized help.</summary>
    /// <returns>The description.</returns>
    procedure GetDescription(): Text[250]
    begin
        exit(DescriptionLbl);
    end;

    /// <summary>Declares the read direction.</summary>
    /// <returns>The direction.</returns>
    procedure GetMessageDirection(): Enum "Msg Direction ori"
    begin
        exit(Enum::"Msg Direction ori"::Outbound);
    end;

    /// <summary>Returns localized search text.</summary>
    /// <returns>The keywords.</returns>
    procedure GetKeywords(): Text
    begin
        exit(KeywordsLbl);
    end;

    /// <summary>Returns localized selection help.</summary>
    /// <returns>The selection description.</returns>
    procedure GetSelectionDescription(): Text
    begin
        exit(DescriptionLbl);
    end;

    /// <summary>Runs the licensed request.</summary>
    /// <param name="Argument">Request and response envelope.</param>
    procedure ExecuteBifrostTask(var Argument: Record "Message Argument ori")
    begin
        Argument.AssertIsLicensed();
        Argument.AssertVersion1();
        Execute(Argument);
    end;

    /// <summary>Validates the request and returns the list or the detail of one correction.</summary>
    /// <param name="Argument">Request and response envelope.</param>
    procedure Execute(var Argument: Record "Message Argument ori")
    var
        Correction: Record "Dimension Correction ori";
        Check: Codeunit "Dim Request Check ori";
        DateReader: Codeunit "Request Value Reader ori";
        Request: JsonObject;
        Token: JsonToken;
        Response: JsonObject;
        IncludeLines: Boolean;
        CorrectionNo: Integer;
        FromDate: Date;
        ToDate: Date;
        StatusText: Text;
        UserText: Text;
        HasCorrectionNo: Boolean;
        DatesAreValid: Boolean;
    begin
        Request := Argument.GetRequestJson();
        MaxRows := 100;
        if Request.Get('maxRows', Token) then
            if not ReadInteger(Token, MaxRows) or (MaxRows < 1) or (MaxRows > 1000) then begin
                MaxRows := 100;
                Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, MaxRowsLbl, 'maxRows', Check.Received(Token), MaxRowsExpectedLbl, MaxRowsNextLbl);
            end;
        if Request.Get('includeLines', Token) then
            if not ReadBoolean(Token, IncludeLines) then
                FormatError(Argument, 'includeLines', Check.Received(Token));
        HasCorrectionNo := Request.Get('correctionNo', Token);
        if HasCorrectionNo then begin
            if not ReadInteger(Token, CorrectionNo) then
                FormatError(Argument, 'correctionNo', Check.Received(Token));
        end else begin
            ReadText(Argument, Request, 'status', StatusText);
            ReadText(Argument, Request, 'userId', UserText);
            DatesAreValid := DateReader.TryReadDate(Argument, Request, 'from', false, FromDate);
            DatesAreValid := DateReader.TryReadDate(Argument, Request, 'to', false, ToDate) and DatesAreValid;
            if DatesAreValid and (FromDate <> 0D) and (ToDate <> 0D) and (FromDate > ToDate) then
                Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, RangeLbl, 'from', Format(FromDate, 0, 9), '', RangeNextLbl);
            if StatusText <> '' then
                if not FilterStatus(Correction, StatusText) then
                    Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, StrSubstNo(StatusLbl, CopyStr(StatusText, 1, 50)), 'status', CopyStr(StatusText, 1, 250), '', StatusNextLbl);
        end;
        if not Check.Finish(Argument) then
            exit;
        if HasCorrectionNo then begin
            if not Correction.Get(CorrectionNo) then begin
                Argument.RespondWithError(Enum::"Bifrost Error Code ori"::RecordNotFound, StrSubstNo(NotFoundLbl, CorrectionNo), 'correctionNo', Format(CorrectionNo), '', NotFoundNextLbl);
                exit;
            end;
            Response := BuildDetail(Correction, IncludeLines);
        end else begin
            if UserText <> '' then
                Correction.SetRange("User ID", CopyStr(UserText, 1, MaxStrLen(Correction."User ID")));
            if (FromDate <> 0D) and (ToDate <> 0D) then
                Correction.SetFilter("Created At", '>=%1&<%2', CreateDateTime(FromDate, 000000T), CreateDateTime(ToDate + 1, 000000T))
            else
                if FromDate <> 0D then
                    Correction.SetFilter("Created At", '>=%1', CreateDateTime(FromDate, 000000T))
                else
                    if ToDate <> 0D then
                        Correction.SetFilter("Created At", '<%1', CreateDateTime(ToDate + 1, 000000T));
            Response := BuildList(Correction);
        end;
        Argument.SetResponseJson(Response);
        Argument."Content Type" := Argument.GetContentTypeJson();
    end;

    local procedure BuildList(var Correction: Record "Dimension Correction ori") Response: JsonObject
    var
        Corrections: JsonArray;
        Count: Integer;
        Truncated: Boolean;
    begin
        Count := 0;
        Correction.Ascending(false);
        if Correction.FindSet() then
            repeat
                if Count = MaxRows then begin
                    Truncated := true;
                    break;
                end;
                Corrections.Add(Header(Correction));
                Count += 1;
            until Correction.Next() = 0;
        Response.Add('status', 'Success');
        Response.Add('count', Count);
        Response.Add('truncated', Truncated);
        Response.Add('corrections', Corrections);
    end;

    local procedure BuildDetail(var Correction: Record "Dimension Correction ori"; IncludeLines: Boolean) Response: JsonObject
    var
        Line: Record "Dim. Correction Line ori";
        Tables: Dictionary of [Integer, Integer];
        TableNos: List of [Integer];
        Lines: JsonArray;
        TableList: JsonArray;
        Total: JsonObject;
        TableNo: Integer;
        LineCount: Integer;
        LinesTruncated: Boolean;
    begin
        LineCount := 0;
        Line.SetRange("Correction No.", Correction."Entry No.");
        if Line.FindSet() then
            repeat
                if not Tables.ContainsKey(Line."Table No.") then begin
                    Tables.Add(Line."Table No.", 0);
                    TableNos.Add(Line."Table No.");
                end;
                Tables.Set(Line."Table No.", Tables.Get(Line."Table No.") + 1);
                if IncludeLines then
                    if LineCount < MaxRows then begin
                        Lines.Add(LineObject(Line));
                        LineCount += 1;
                    end else
                        LinesTruncated := true;
            until Line.Next() = 0;
        foreach TableNo in TableNos do begin
            Clear(Total);
            Total.Add('tableNo', TableNo);
            Total.Add('table', Registry.NameOf(TableNo));
            Total.Add('rows', Tables.Get(TableNo));
            TableList.Add(Total);
        end;
        Response.Add('status', 'Success');
        Response.Add('correction', Header(Correction));
        Response.Add('tables', TableList);
        if IncludeLines then begin
            Response.Add('lineCount', LineCount);
            Response.Add('linesTruncated', LinesTruncated);
            Response.Add('lines', Lines);
        end;
    end;

    local procedure Header(var Correction: Record "Dimension Correction ori") Result: JsonObject
    begin
        Result.Add('correctionNo', Correction."Entry No.");
        Result.Add('status', StatusName(Correction.Status));
        Result.Add('userId', Correction."User ID");
        Result.Add('createdAt', Format(Correction."Created At", 0, 9));
        Result.Add('reason', Correction.Reason);
        Result.Add('source', Correction.Source);
        Result.Add('rowCount', Correction."Row Count");
        Result.Add('error', Correction.Error);
    end;

    local procedure LineObject(var Line: Record "Dim. Correction Line ori") Result: JsonObject
    begin
        Result.Add('lineNo', Line."Line No.");
        Result.Add('tableNo', Line."Table No.");
        Result.Add('table', Registry.NameOf(Line."Table No."));
        Result.Add('key', Line."Key Text");
        Result.Add('recordSystemId', Format(Line."Record SystemId", 0, 4));
        Result.Add('oldDimensionSetId', Line."Old Dimension Set ID");
        Result.Add('newDimensionSetId', Line."New Dimension Set ID");
        Result.Add('oldDimensions', SetToArray(Line."Old Dimension Set ID"));
        Result.Add('newDimensions', SetToArray(Line."New Dimension Set ID"));
    end;

    local procedure SetToArray(SetId: Integer) Result: JsonArray
    var
        SetEntry: Record "Dimension Set Entry";
        Entry: JsonObject;
    begin
        SetEntry.SetRange("Dimension Set ID", SetId);
        if SetEntry.FindSet() then
            repeat
                Clear(Entry);
                Entry.Add('code', SetEntry."Dimension Code");
                Entry.Add('value', SetEntry."Dimension Value Code");
                Result.Add(Entry);
            until SetEntry.Next() = 0;
    end;


    local procedure StatusName(Status: Enum "Dim. Correction Status ori"): Text
    begin
        exit(Status.Names().Get(Status.Ordinals().IndexOf(Status.AsInteger())));
    end;

    local procedure FilterStatus(var Correction: Record "Dimension Correction ori"; StatusText: Text): Boolean
    var
        Names: List of [Text];
        Ordinals: List of [Integer];
        Index: Integer;
    begin
        Names := Correction.Status.Names();
        Ordinals := Correction.Status.Ordinals();
        for Index := 1 to Names.Count() do
            if LowerCase(Names.Get(Index)) = LowerCase(StatusText) then begin
                Correction.SetRange(Status, Ordinals.Get(Index));
                exit(true);
            end;
        exit(false);
    end;

    local procedure ReadInteger(Token: JsonToken; var Value: Integer): Boolean
    var
        Serialized: Text;
    begin
        if not Token.IsValue() then
            exit(false);
        Token.WriteTo(Serialized);
        exit(Evaluate(Value, Serialized));
    end;

    local procedure ReadBoolean(Token: JsonToken; var Value: Boolean): Boolean
    begin
        if not Token.IsValue() then
            exit(false);
        if Token.AsValue().IsNull() then
            exit(false);
        if not (LowerCase(Format(Token.AsValue().AsText())) in ['true', 'false']) then
            exit(false);
        Value := Token.AsValue().AsBoolean();
        exit(true);
    end;

    local procedure ReadText(var Argument: Record "Message Argument ori"; Request: JsonObject; Name: Text; var Value: Text): Boolean
    var
        Check: Codeunit "Dim Request Check ori";
        Received: Text;
        Token: JsonToken;
        Serialized: Text;
        Wrapper: JsonArray;
    begin
        Value := '';
        if not Request.Get(Name, Token) then
            exit(true);
        Received := Check.Received(Token);
        if Token.IsValue() then begin
            Token.WriteTo(Serialized);
            if CopyStr(Serialized, 1, 1) = '"' then begin
                Wrapper.ReadFrom('[' + Serialized + ']');
                Wrapper.Get(0, Token);
                Value := Token.AsValue().AsText();
                exit(true);
            end;
        end;
        FormatError(Argument, Name, Received);
        exit(false);
    end;

    local procedure FormatError(var Argument: Record "Message Argument ori"; Name: Text; Received: Text)
    begin
        Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, StrSubstNo(FormatLbl, Name), Name, Received, '', FormatNextLbl);
    end;

    /// <summary>Returns the envelope contract chapter.</summary>
    /// <param name="Envelope">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetEnvelope(var Envelope: JsonObject): Boolean
    var
        Subject: JsonObject;
        Forms: JsonArray;
    begin
        Subject.Add('use', 'notUsed');
        Subject.Add('forms', Forms);
        Envelope.Add('subject', Subject);
        Envelope.Add('dataRequired', false);
        Envelope.Add('version', '1.0');
        Envelope.Add('contentType', 'text/json');
        Envelope.Add('endpoint', 'POST /queues');
        exit(true);
    end;

    /// <summary>No target chapter.</summary>
    /// <param name="Target">Unused.</param>
    /// <returns>False.</returns>
    procedure GetTarget(var Target: JsonArray): Boolean
    begin
        exit(false);
    end;

    /// <summary>Returns the parameters contract chapter.</summary>
    /// <param name="Parameters">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetParameters(var Parameters: JsonArray): Boolean
    var
        Contracts: Codeunit "Msg Contract Mgt ori";
    begin
        Parameters.Add(Contracts.Parameter('correctionNo', 'integer', false, 'The correction to return in detail. Omit it to list corrections.'));
        Parameters.Add(Contracts.Parameter('includeLines', 'boolean', false, 'With correctionNo: also return the lines with oldDimensions and newDimensions as {code,value} lists. Default false.'));
        Parameters.Add(Contracts.Parameter('status', 'string', false, 'List filter: Running, Completed, Failed or Undone.'));
        Parameters.Add(Contracts.Parameter('userId', 'string', false, 'List filter: the user who ran the correction, as in userId of the result.'));
        Parameters.Add(Contracts.Parameter('from', 'string', false, 'List filter: corrections created on or after this date, YYYY-MM-DD.'));
        Parameters.Add(Contracts.Parameter('to', 'string', false, 'List filter: corrections created on or before this date, YYYY-MM-DD.'));
        Parameters.Add(Contracts.Parameter('maxRows', 'integer', false, 'Maximum corrections (list) or lines (detail with includeLines), 1 to 1000. Default 100.'));
        exit(true);
    end;

    /// <summary>Returns the response contract chapter.</summary>
    /// <param name="Response">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetResponse(var Response: JsonObject): Boolean
    var
        Contracts: Codeunit "Msg Contract Mgt ori";
        Fields: JsonArray;
        Field: JsonObject;
        HeaderChildren: JsonArray;
        TableChildren: JsonArray;
        LineChildren: JsonArray;
    begin
        HeaderChildren.Add(Contracts.ResponseField('correctionNo', 'integer', 'The correction number; Dimensions.Correction.Undo takes it.'));
        HeaderChildren.Add(Contracts.ResponseField('status', 'string', 'Running, Completed, Failed or Undone.'));
        HeaderChildren.Add(Contracts.ResponseField('userId', 'string', 'The user who ran the correction.'));
        HeaderChildren.Add(Contracts.ResponseField('createdAt', 'string', 'When the correction was logged (ISO 8601).'));
        HeaderChildren.Add(Contracts.ResponseField('reason', 'string', 'The reason given.'));
        HeaderChildren.Add(Contracts.ResponseField('source', 'string', 'The message type and invocation source.'));
        HeaderChildren.Add(Contracts.ResponseField('rowCount', 'integer', 'Rows the correction covers.'));
        HeaderChildren.Add(Contracts.ResponseField('error', 'string', 'The error of a Failed correction; empty otherwise.'));
        Fields.Add(Contracts.ResponseField('status', 'string', 'Success.'));
        Fields.Add(Contracts.ResponseField('count', 'integer', 'List: the number of corrections returned.'));
        Fields.Add(Contracts.ResponseField('truncated', 'boolean', 'List: true when more corrections match than maxRows.'));
        Field := Contracts.ResponseField('corrections', 'array', 'List: the corrections, newest first.');
        Field.Add('children', HeaderChildren);
        Fields.Add(Field);
        Clear(Field);
        Field := Contracts.ResponseField('correction', 'object', 'Detail: the correction header, with the same fields as a list entry.');
        Field.Add('children', HeaderChildren);
        Fields.Add(Field);
        TableChildren.Add(Contracts.ResponseField('tableNo', 'integer', 'The table number.'));
        TableChildren.Add(Contracts.ResponseField('table', 'string', 'Registry name, as used in target; document lines carry the name plus Line.'));
        TableChildren.Add(Contracts.ResponseField('rows', 'integer', 'Rows of the correction in the table, as logged so far.'));
        Clear(Field);
        Field := Contracts.ResponseField('tables', 'array', 'Detail: the logged rows per table.');
        Field.Add('children', TableChildren);
        Fields.Add(Field);
        Fields.Add(Contracts.ResponseField('lineCount', 'integer', 'Detail with includeLines: the number of lines returned.'));
        Fields.Add(Contracts.ResponseField('linesTruncated', 'boolean', 'Detail with includeLines: true when the correction has more lines than maxRows.'));
        LineChildren.Add(Contracts.ResponseField('lineNo', 'integer', 'The log line number.'));
        LineChildren.Add(Contracts.ResponseField('table', 'string', 'Registry name, as used in target; document lines carry the name plus Line.'));
        LineChildren.Add(Contracts.ResponseField('key', 'string', 'The row key as JSON text.'));
        LineChildren.Add(Contracts.ResponseField('recordSystemId', 'string', 'The SystemId of the corrected row.'));
        LineChildren.Add(Contracts.ResponseField('oldDimensions', 'array', 'The dimensions before the correction, as {code,value}.'));
        LineChildren.Add(Contracts.ResponseField('newDimensions', 'array', 'The dimensions after the correction, as {code,value}.'));
        Clear(Field);
        Field := Contracts.ResponseField('lines', 'array', 'Detail with includeLines: the log lines.');
        Field.Add('children', LineChildren);
        Fields.Add(Field);
        Response.Add('contentType', 'text/json');
        Response.Add('fields', Fields);
        exit(true);
    end;

    /// <summary>Returns the errors contract chapter.</summary>
    /// <param name="Errors">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetErrors(var Errors: JsonArray): Boolean
    var
        Contracts: Codeunit "Msg Contract Mgt ori";
    begin
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, 'A parameter has the wrong type, or a date is not YYYY-MM-DD.', 'Send the types described in the parameters chapter.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::InvalidParameter, 'maxRows outside 1-1000, an unknown status, or from after to.', 'Follow the parameters chapter.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::RecordNotFound, 'correctionNo does not exist.', 'List the corrections without correctionNo.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::UnknownParameter, 'With strict true, the request data has a key that this type does not declare. Without strict the same key only gives a warning with this code in warnings[], and the answer is otherwise unchanged.', 'Remove the key or use the declared name; see the parameters chapter.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::MultipleErrors, 'Two or more request values are wrong. Every problem is listed in errors[] with its parameter path (for example changes[1].action), the value received and what was expected.', 'Fix every listed parameter and send the request again.'));
        exit(true);
    end;

    /// <summary>Returns the effect contract chapter.</summary>
    /// <param name="Effect">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetEffect(var Effect: JsonObject): Boolean
    begin
        Effect.Add('effect', 'read');
        Effect.Add('changes', 'Nothing is written.');
        Effect.Add('idempotent', true);
        Effect.Add('permissionSet', 'BIFROST DIMRead ori');
        exit(true);
    end;

    /// <summary>Foundation supplies the metering chapter.</summary>
    /// <param name="Metering">Unused.</param>
    /// <returns>False.</returns>
    procedure GetMetering(var Metering: JsonObject): Boolean
    begin
        exit(false);
    end;

    /// <summary>Returns the related contract chapter.</summary>
    /// <param name="Related">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetRelated(var Related: JsonArray): Boolean
    var
        Contracts: Codeunit "Msg Contract Mgt ori";
    begin
        Related.Add(Contracts.RelatedEntry('Dimensions.Correction.Run', 'Starts a correction; a large one runs in the background and is followed here.'));
        exit(true);
    end;

    /// <summary>No workflow chapter.</summary>
    /// <param name="Workflow">Unused.</param>
    /// <returns>False.</returns>
    procedure GetWorkflow(var Workflow: JsonObject): Boolean
    begin
        exit(false);
    end;

    /// <summary>Returns the examples contract chapter.</summary>
    /// <param name="Examples">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetExamples(var Examples: JsonArray): Boolean
    var
        Contracts: Codeunit "Msg Contract Mgt ori";
    begin
        Examples.Add(Contracts.Example('List the failed corrections of a user', '{"type":"Dimensions.Correction.Get","data":{"status":"Failed","userId":"ANNA","maxRows":10}}', '{"status":"Success","count":1,"truncated":false,"corrections":[{"correctionNo":8,"status":"Failed","userId":"ANNA","createdAt":"2026-12-01T10:15:00Z","reason":"Wrong department","source":"Dimensions.Correction.Run","rowCount":2400,"error":"The background correction stopped in batch 3: ..."}]}'));
        Examples.Add(Contracts.Example('One correction with its lines', '{"type":"Dimensions.Correction.Get","data":{"correctionNo":7,"includeLines":true,"maxRows":50}}', '{"status":"Success","correction":{"correctionNo":7,"status":"Completed"},"tables":[{"tableNo":17,"table":"G/L Entry","rows":1}],"lineCount":1,"linesTruncated":false,"lines":[{"lineNo":10000,"table":"G/L Entry","oldDimensions":[{"code":"DEPARTMENT","value":"ADM"}],"newDimensions":[{"code":"DEPARTMENT","value":"SALES"}]}]}'));
        exit(true);
    end;

    /// <summary>Returns the overview contract chapter.</summary>
    /// <param name="Overview">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetOverview(var Overview: Text): Boolean
    begin
        Overview := DescriptionLbl;
        exit(true);
    end;

    /// <summary>Returns the notes contract chapter.</summary>
    /// <param name="Notes">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetNotes(var Notes: Text): Boolean
    begin
        Notes := NotesLbl;
        exit(true);
    end;
}
