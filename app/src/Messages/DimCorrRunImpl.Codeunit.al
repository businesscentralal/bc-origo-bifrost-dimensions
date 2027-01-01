namespace Origo.Bifrost.Dimensions;

using Origo.Bifrost;

/// <summary>
/// Dimensions.Correction.Run: applies a previewed dimension correction synchronously or in background batches and records it in the correction log.
/// It recomputes the preview, refuses a stale preview token, writes only the rows the preview marked ok and never changes an amount,
/// account, date or document number.
/// </summary>
codeunit 10076513 "Dim Corr Run Impl ori" implements "Msg Interface ori", "Msg Discovery ori", "Msg Contract ori"
{
    Access = Internal;
    Permissions = tabledata "Dimension Corr. Setup ori" = r,
                  tabledata "Dimension Correction ori" = rim,
                  tabledata "Dim. Correction Line ori" = r;

    var
        Registry: Codeunit "Dim Target Registry ori";
        PartialParameterLbl: Label 'Default false. A documentNo selection is refused as a whole when any row is refused. Set true to write only the ok rows. entryNos selections keep per-row behaviour.', Comment = 'is-IS=Sjálfgefið false. Vali eftir documentNo er hafnað í heild ef einhverri línu er hafnað. Settu true til að skrifa aðeins samþykktar línur. Val eftir entryNos heldur hegðun fyrir hverja línu.';
        PartialNotesLbl: Label 'For documentNo selections, any refused row refuses the whole document by default. Preview returns documentRefused and documents with status and refusedRows (table, key, reason). Run returns PreconditionFailed before writing or logging any document in the request. Fix the cause, or send allowPartial: true to write only ok rows. Send the same allowPartial in Preview and Run: it is part of previewToken. entryNos selections keep per-row behaviour. The same validation runs before scheduling and before background writes.', Comment = 'is-IS=Við val eftir documentNo er öllu skjalinu sjálfgefið hafnað ef einhverri línu er hafnað. Preview skilar documentRefused og documents með status og refusedRows (tafla, lykill, ástæða). Run skilar PreconditionFailed áður en nokkurt skjal í beiðninni er skrifað eða skráð. Lagaðu orsökina eða sendu allowPartial: true til að skrifa aðeins samþykktar línur. Sendu sama allowPartial í Preview og Run: það er hluti af previewToken. Val eftir entryNos heldur hegðun fyrir hverja línu. Sama athugun fer fram fyrir tímasetningu og áður en skrifað er í bakgrunni.';
        DocumentRefusedLbl: Label 'The request contains a refused document. Nothing was written. Refused rows (table, key, reason): %1', Comment = '%1 = document verdicts with refused rows; is-IS=Beiðnin inniheldur skjal sem var hafnað. Ekkert var skrifað. Línur sem var hafnað (tafla, lykill, ástæða): %1';
        DocumentRefusedNextLbl: Label 'Fix the cause and preview again, or send allowPartial: true to write only the ok rows.', Comment = 'is-IS=Lagaðu orsökina og forskoðaðu aftur, eða sendu allowPartial: true til að skrifa aðeins samþykktar línur.';
        DescriptionLbl: Label 'Applies a previewed dimension correction to posted entries and documents and records it in the correction log. Large ones run in the background. Undoable.', MaxLength = 250, Comment = 'is-IS=Framkvæmir forskoðaða víddaleiðréttingu á bókuðum færslum og skjölum og skráir hana í leiðréttingarskrána. Stórar keyrast í bakgrunni. Hægt að afturkalla.';
        KeywordsLbl: Label 'dimension correction, run correction, apply dimension change, correct dimensions, change department, correction log, posted documents, analysis views', Comment = 'is-IS=víddaleiðrétting, framkvæma leiðréttingu, breyta víddum, leiðrétta víddir, breyta deild, leiðréttingarskrá, bókuð skjöl, greiningarsýnir';
        PostingPeriodNotesLbl: Label 'Rows with a non-empty posting date outside the allowed posting period are refused (PostingDateClosed in Preview; PreconditionFailed for Undo). Allow Posting From and Allow Posting To in General Ledger Setup define the inclusive range. If either bound is set for the current user in User Setup, that user range replaces the company range; an empty bound is open. Run recomputes this check, including background runs. Undo refuses the entire correction without writing if any logged row is outside the period. The refusal names the date, range and setup source. Open the period in General Ledger Setup or change the user range in User Setup before retrying, or correct only rows inside the period.', Comment = 'is-IS=Línum með bókunardagsetningu utan leyfilegs bókunartímabils er hafnað (PostingDateClosed í Preview; PreconditionFailed við afturköllun). Leyfa bókun frá og Leyfa bókun til í Uppsetning fjárhags skilgreina tímabilið með báðum endadögum. Ef annað hvort mark er sett fyrir núverandi notanda í Uppsetning notanda kemur tímabil notandans í stað tímabils fyrirtækisins; tómt mark er opið. Run endurmetur þessa athugun, einnig í bakgrunnskeyrslum. Afturköllun hafnar allri leiðréttingunni án breytinga ef einhver skráð lína er utan tímabilsins. Synjunin nefnir dagsetningu, tímabil og uppruna uppsetningar. Opnaðu tímabilið í Uppsetning fjárhags eða breyttu tímabili notandans í Uppsetning notanda áður en þú reynir aftur, eða leiðréttu aðeins línur innan tímabilsins.';
        NotesLbl: Label 'Submit to POST /queues with the same selection, changes and reason as Dimensions.Correction.Preview, and the previewToken from it. The preview is recomputed; if the token no longer matches (any row''s Dimension Set ID changed) the call is refused with PreconditionFailed and nextStep "preview again". Only rows with status ok are written; skipped and refused rows never are. At or below backgroundThreshold, the correction is one transaction: any error rolls everything back and names the row. The correction is logged (correctionNo). When a G/L Entry was corrected, analysis views that include a changed dimension are rebuilt and listed in analysisViews. More ok rows than the setup''s backgroundThreshold are run in the background: the correction is logged with status Running, a background task writes it in batches of 500 rows (each batch committed with its own log lines) and the response returns correctionNo and status "Running" at once. Follow it with Dimensions.Correction.Get; it ends Completed, or Failed with the error, and the batches written before a failure stay logged so Undo can restore them. A background run reports no analysisViews; the views that include a changed dimension are rebuilt when it completes.', Comment = 'is-IS=Sendist á POST /queues með sama selection, changes og reason og í Dimensions.Correction.Preview og previewToken þaðan. Forskoðunin er endurreiknuð; ef lykillinn passar ekki lengur (víddarsett einhverrar línu breyttist) er kallinu hafnað með PreconditionFailed og nextStep "preview again". Aðeins línur með stöðuna ok eru skrifaðar; sniðgengnar og hafnaðar línur aldrei. Við eða undir backgroundThreshold er leiðréttingin ein færsla: öll villa afturkallar allt og nefnir línuna. Leiðréttingin er skráð (correctionNo). Þegar G/L Entry var leiðrétt eru greiningarsýnir sem innihalda breytta vídd endurbyggðar og taldar upp í analysisViews. Fleiri ok línur en backgroundThreshold í uppsetningu eru keyrðar í bakgrunni: leiðréttingin er skráð með stöðuna Running, bakgrunnsverk skrifar hana í lotum með 500 línum (hver lota er vistuð með eigin skráarlínum) og svarið skilar strax correctionNo og status "Running". Fylgstu með með Dimensions.Correction.Get; hún endar sem Completed, eða Failed með villunni, og lotur sem voru skrifaðar fyrir bilun haldast skráðar svo Undo geti endurheimt þær. Bakgrunnskeyrsla skilar ekki analysisViews; greiningarsýnir sem innihalda breytta vídd eru endurbyggðar þegar henni lýkur.';
        PreviewAgainLbl: Label 'preview again', Comment = 'is-IS=forskoðaðu aftur';
        StaleLbl: Label 'The previewToken no longer matches: a selected row''s dimension set changed, or the selection or changes differ from the preview.', Comment = 'is-IS=previewToken passar ekki lengur: víddarsett valinnar línu breyttist, eða valið eða breytingarnar eru ekki þær sömu og í forskoðun.';
        NothingLbl: Label 'No row can be corrected: every row is skipped or refused.', Comment = 'is-IS=Engin lína er leiðréttanleg: allar línur eru sniðgengnar eða hafnað.';
        NothingNextLbl: Label 'preview again, and change the selection or the changes', Comment = 'is-IS=forskoðaðu aftur og breyttu valinu eða breytingunum';
        NoTaskLbl: Label '%1 rows would be corrected in the background, but background tasks cannot be created in this session.', Comment = '%1 = rows; is-IS=%1 línur yrðu leiðréttar í bakgrunni, en ekki er hægt að stofna bakgrunnsverk í þessari lotu.';
        NoTaskNextLbl: Label 'Narrow the selection to at most the background threshold, or raise backgroundThreshold with Dimensions.Setup.Set.', Comment = 'is-IS=Þrengdu valið niður í í mesta lagi bakgrunnsmörkin, eða hækkaðu backgroundThreshold með Dimensions.Setup.Set.';
        TooManyLbl: Label 'The selection has more than %1 rows.', Comment = '%1 = rows; is-IS=Valið inniheldur fleiri en %1 línur.';
        TooManyNextLbl: Label 'narrow the selection', Comment = 'is-IS=þrengdu valið';
        TokenExpectedLbl: Label 'text', Comment = 'is-IS=texti';
        TokenFormatLbl: Label 'previewToken has the wrong type.', Comment = 'is-IS=previewToken er af röngu tagi.';
        TokenFormatNextLbl: Label 'Send previewToken as the text returned by Dimensions.Correction.Preview.', Comment = 'is-IS=Sendu previewToken sem textann úr Dimensions.Correction.Preview.';

    /// <summary>Reports availability for users who may write the correction log.</summary>
    /// <returns>True when the user has the required permission.</returns>
    procedure IsEnabled(): Boolean
    var
        Correction: Record "Dimension Correction ori";
    begin
        exit(Correction.WritePermission());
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

    /// <summary>Declares the write direction.</summary>
    /// <returns>The direction.</returns>
    procedure GetMessageDirection(): Enum "Msg Direction ori"
    begin
        exit(Enum::"Msg Direction ori"::Inbound);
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

    /// <summary>Validates the request, recomputes the preview, refuses a stale token and writes the correction.</summary>
    /// <param name="Argument">Request and response envelope.</param>
    procedure Execute(var Argument: Record "Message Argument ori")
    var
        Setup: Record "Dimension Corr. Setup ori";
        Correction: Record "Dimension Correction ori";
        PreviewImpl: Codeunit "Dim Corr Preview Impl ori";
        Check: Codeunit "Dim Request Check ori";
        Engine: Codeunit "Dim Corr. Engine ori";
        Writer: Codeunit "Dim Corr. Writer ori";
        Selection: JsonArray;
        Changes: JsonArray;
        Preview: JsonObject;
        Request: JsonObject;
        Token: JsonToken;
        Reason: Text;
        SentToken: Text;
        OkCount: Integer;
        RefusedDetails: Text;
    begin
        PreviewImpl.CollectRequest(Argument);
        Request := Argument.GetRequestJson();
        if Request.Get('previewToken', Token) then
            if not ReadToken(Token, SentToken) then
                Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, TokenFormatLbl, 'previewToken', Check.Received(Token), TokenExpectedLbl, TokenFormatNextLbl);
        if not Check.Finish(Argument) then
            exit;
        PreviewImpl.GetParsed(Selection, Changes, Reason);
        Engine.SetAllowPartial(PreviewImpl.GetAllowPartial());
        if not Engine.Preview(Selection, Changes, 100000, Preview) then begin
            Argument.RespondWithError(Enum::"Bifrost Error Code ori"::InvalidParameter, StrSubstNo(TooManyLbl, 100000), 'selection', '', '', TooManyNextLbl);
            exit;
        end;
        if (SentToken <> '') and (SentToken <> Preview.GetText('previewToken')) then begin
            Argument.RespondWithError(Enum::"Bifrost Error Code ori"::PreconditionFailed, StaleLbl, 'previewToken', '', '', PreviewAgainLbl);
            exit;
        end;
        if Preview.GetBoolean('documentRefused') then begin
            Preview.GetArray('documents').WriteTo(RefusedDetails);
            Argument.RespondWithError(Enum::"Bifrost Error Code ori"::PreconditionFailed, StrSubstNo(DocumentRefusedLbl, RefusedDetails), 'selection', '', '', DocumentRefusedNextLbl);
            exit;
        end;
        OkCount := Preview.GetInteger('okCount');
        if OkCount = 0 then begin
            Argument.RespondWithError(Enum::"Bifrost Error Code ori"::PreconditionFailed, NothingLbl, 'selection', '', '', NothingNextLbl);
            exit;
        end;
        Setup.ReadIsolation := IsolationLevel::ReadCommitted;
        Setup.GetOrDefault();
        if OkCount > Setup."Background Threshold" then begin
            StartBackground(Argument, Selection, Changes, Preview, CopyStr(Reason, 1, MaxStrLen(Correction.Reason)), OkCount);
            exit;
        end;
        Writer.Setup(Engine.GetRunRows(), Engine.GetChangedCodes(), OkCount, CopyStr(Reason, 1, MaxStrLen(Correction.Reason)), CopyStr(Argument.GetMessageTypeName() + ' ' + Format(Argument.GetInvocationSource()), 1, MaxStrLen(Correction.Source)));
        Writer.Run();
        Argument.SetResponseJson(BuildResponse(Writer.GetCorrectionNo(), Preview, Writer));
        Argument."Content Type" := Argument.GetContentTypeJson();
    end;

    local procedure StartBackground(var Argument: Record "Message Argument ori"; Selection: JsonArray; Changes: JsonArray; Preview: JsonObject; Reason: Text[250]; OkCount: Integer)
    var
        Correction: Record "Dimension Correction ori";
        Request: JsonObject;
        Response: JsonObject;
        Stream: OutStream;
        TaskId: Guid;
        Skip: Boolean;
    begin
        OnBeforeScheduleTask(Skip);
        if not Skip then
            if not TaskScheduler.CanCreateTask() then begin
                Argument.RespondWithError(Enum::"Bifrost Error Code ori"::PreconditionFailed, StrSubstNo(NoTaskLbl, OkCount), 'selection', '', '', NoTaskNextLbl);
                exit;
            end;
        Request.Add('selection', Selection);
        Request.Add('changes', Changes);
        Request.Add('allowPartial', Preview.GetBoolean('allowPartial'));
        Request.Add('previewToken', Preview.GetText('previewToken'));
        Correction.Init();
        Correction.Status := Correction.Status::Running;
        Correction."User ID" := CopyStr(UserId(), 1, MaxStrLen(Correction."User ID"));
        Correction."Created At" := CurrentDateTime();
        Correction.Reason := Reason;
        Correction.Source := CopyStr(Argument.GetMessageTypeName() + ' ' + Format(Argument.GetInvocationSource()), 1, MaxStrLen(Correction.Source));
        Correction."Row Count" := OkCount;
        Correction.Request.CreateOutStream(Stream, TextEncoding::UTF8);
        Request.WriteTo(Stream);
        Correction.Insert(false);
        if not Skip then
            TaskId := TaskScheduler.CreateTask(Codeunit::"Dim Corr Background ori", Codeunit::"Dim Corr Task Failed ori", true, CompanyName(), 0DT, Correction.RecordId());
        Response.Add('status', 'Running');
        Response.Add('correctionNo', Correction."Entry No.");
        Response.Add('rowCount', OkCount);
        Response.Add('skippedCount', Preview.GetInteger('skippedCount'));
        Response.Add('refusedCount', Preview.GetInteger('refusedCount'));
        Response.Add('background', true);
        Argument.SetResponseJson(Response);
        Argument."Content Type" := Argument.GetContentTypeJson();
    end;

    /// <summary>Lets a test keep the background task from being scheduled, so it can run the task codeunit itself.</summary>
    /// <param name="Skip">Set to true to log the correction as Running without creating a task.</param>
    [IntegrationEvent(false, false)]
    procedure OnBeforeScheduleTask(var Skip: Boolean)
    begin
    end;

    local procedure BuildResponse(CorrectionNo: Integer; Preview: JsonObject; var Writer: Codeunit "Dim Corr. Writer ori") Response: JsonObject
    var
        Totals: JsonArray;
        Total: JsonObject;
        Views: JsonArray;
        TableName: Text;
        ViewCode: Text;
        Written: Integer;
    begin
        foreach TableName in Writer.GetTableNames() do begin
            Clear(Total);
            Total.Add('table', TableName);
            Total.Add('rows', Writer.GetTableCount(TableName));
            Totals.Add(Total);
            Written += Writer.GetTableCount(TableName);
        end;
        foreach ViewCode in Writer.GetViewCodes() do
            Views.Add(ViewCode);
        Response.Add('status', 'Success');
        Response.Add('correctionNo', CorrectionNo);
        Response.Add('rowCount', Written);
        Response.Add('skippedCount', Preview.GetInteger('skippedCount'));
        Response.Add('refusedCount', Preview.GetInteger('refusedCount'));
        Response.Add('totals', Totals);
        Response.Add('analysisViews', Views);
    end;

    local procedure ReadToken(Token: JsonToken; var Value: Text): Boolean
    var
        Serialized: Text;
        Wrapper: JsonArray;
    begin
        if not Token.IsValue() then
            exit(false);
        Token.WriteTo(Serialized);
        if CopyStr(Serialized, 1, 1) <> '"' then
            exit(false);
        Wrapper.ReadFrom('[' + Serialized + ']');
        Wrapper.Get(0, Token);
        Value := Token.AsValue().AsText();
        exit(true);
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
        Envelope.Add('dataRequired', true);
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
        Parameters.Add(Contracts.Parameter('selection', 'array', true, 'The same selection as Dimensions.Correction.Preview: array of {target, entryNos} and/or {documentNo, target}. Registry names: ' + Registry.ValidNames() + '.'));
        Parameters.Add(Contracts.Parameter('allowPartial', 'boolean', false, PartialParameterLbl));
        Parameters.Add(Contracts.Parameter('changes', 'array', true, 'The same changes as the preview: array of {code, action, value}; action "set" or "remove".'));
        Parameters.Add(Contracts.Parameter('reason', 'string', false, 'Why the correction is made; stored in the correction log. Required when the setup has requireReason true (Dimensions.Setup.Get).'));
        Parameters.Add(Contracts.Parameter('previewToken', 'string', false, 'The previewToken from Dimensions.Correction.Preview. When sent, the preview is recomputed and the run is refused with PreconditionFailed if it no longer matches.'));
        exit(true);
    end;

    /// <summary>Returns the response contract chapter.</summary>
    /// <param name="Response">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetResponse(var Response: JsonObject): Boolean
    var
        Contracts: Codeunit "Msg Contract Mgt ori";
        Fields: JsonArray;
        TotalChildren: JsonArray;
        Field: JsonObject;
    begin
        Fields.Add(Contracts.ResponseField('status', 'string', 'Success, or Running when more rows than the setup''s backgroundThreshold were queued for a background run.'));
        Fields.Add(Contracts.ResponseField('background', 'boolean', 'true only for a background run (status Running); the rows are written later, follow it with Dimensions.Correction.Get.'));
        Fields.Add(Contracts.ResponseField('correctionNo', 'integer', 'The entry number of the correction log; it is what Dimensions.Correction.Undo takes.'));
        Fields.Add(Contracts.ResponseField('rowCount', 'integer', 'Rows corrected.'));
        Fields.Add(Contracts.ResponseField('skippedCount', 'integer', 'Rows the preview skipped; never written.'));
        Fields.Add(Contracts.ResponseField('refusedCount', 'integer', 'Rows the preview refused; never written.'));
        TotalChildren.Add(Contracts.ResponseField('table', 'string', 'Registry name; document lines carry the name plus Line.'));
        TotalChildren.Add(Contracts.ResponseField('rows', 'integer', 'Rows corrected in the table.'));
        Field := Contracts.ResponseField('totals', 'array', 'Rows corrected per table.');
        Field.Add('children', TotalChildren);
        Fields.Add(Field);
        Fields.Add(Contracts.ResponseField('analysisViews', 'array', 'Codes of the analysis views that were updated because a G/L Entry changed; empty otherwise.'));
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
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::MissingParameter, 'selection or changes is missing, or reason is missing while the setup requires it.', 'Send the missing parameter; read requireReason with Dimensions.Setup.Get.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::InvalidParameter, 'Unknown target, a selection item or change without the needed fields, or an unknown action.', 'Follow the parameters chapter; nothing was corrected.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, 'A parameter has the wrong type, or a key in entryNos of a ledger target is not a whole number.', 'Send arrays and text as described; allowPartial must be a JSON boolean.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::RecordNotFound, 'A key in entryNos has no row in the target, or is a production order that is not finished. parameter names the key, for example selection[1].entryNos[2]. The whole request is refused and nothing is written or logged, also with allowPartial. If a row disappears after a background run was queued, that correction is Failed instead.', 'Find valid keys with Dimensions.Entries.Find.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::PreconditionFailed, PartialNotesLbl, DocumentRefusedNextLbl));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::PreconditionFailed, 'The previewToken is stale (nextStep "preview again"), no row can be corrected (including posting dates outside the allowed period), or a background run is needed but background tasks cannot be created.', 'Preview again or narrow the selection.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::BusinessCentralError, 'A row failed while writing; the message names the table and key. At or below backgroundThreshold, everything is rolled back and no log entry remains. Above the threshold, Dimensions.Correction.Get reports status Failed with the error; completed batches and their log lines remain.', 'For a synchronous failure, fix or leave out the named row and preview again. For a failed background correction, inspect its recorded lines before retrying; completed batches have already changed those rows.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::UnknownParameter, 'The request data has a key that this type does not declare, also with strict false. Nothing was executed. parameter names the key; with two or more unknown keys the code is the same and errors[] lists each one. Only keys at the top level of data are checked.', 'Remove the key or use the declared name; see the parameters chapter.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::MultipleErrors, 'Two or more request values are wrong. Every problem is listed in errors[] with its parameter path (for example changes[1].action), the value received and what was expected.', 'Fix every listed parameter and send the request again.'));
        exit(true);
    end;

    /// <summary>Returns the effect contract chapter.</summary>
    /// <param name="Effect">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetEffect(var Effect: JsonObject): Boolean
    begin
        Effect.Add('effect', 'write');
        Effect.Add('changes', 'Sets the Dimension Set ID and the Global and Shortcut Dimension code fields derived from it on the ok rows of posted ledger entries and documents, rebuilds affected analysis views and writes the correction log. Never changes amounts, accounts, dates or document numbers. Reversible through Dimensions.Correction.Undo.');
        Effect.Add('idempotent', false);
        Effect.Add('permissionSet', 'BIFROST DIMFull ori');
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
        Related.Add(Contracts.RelatedEntry('Dimensions.Correction.Preview', 'Always preview first; the previewToken comes from it.'));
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
        Examples.Add(Contracts.Example('Apply a previewed department change on one G/L transaction', '{"type":"Dimensions.Correction.Run","data":{"selection":[{"target":"G/L Entry","entryNos":[1042]}],"changes":[{"code":"DEPARTMENT","action":"set","value":"SALES"}],"reason":"Posted to the wrong department","previewToken":"3F2A..."}}', '{"status":"Success","correctionNo":7,"rowCount":1,"skippedCount":0,"refusedCount":0,"totals":[{"table":"G/L Entry","rows":1}],"analysisViews":["DEPT"]}'));
        Examples.Add(Contracts.Example('A correction above the background threshold runs in the background (here the setup has backgroundThreshold 2; the default is 500)', '{"type":"Dimensions.Correction.Run","data":{"selection":[{"target":"G/L Entry","entryNos":[1,2,3]}],"changes":[{"code":"DEPARTMENT","action":"set","value":"SALES"}],"reason":"Posted to the wrong department","previewToken":"3F2A..."}}', '{"status":"Running","correctionNo":8,"rowCount":3,"skippedCount":0,"refusedCount":0,"background":true}'));
        Examples.Add(Contracts.Example('A stale preview is refused', '{"type":"Dimensions.Correction.Run","data":{"selection":[{"target":"G/L Entry","entryNos":[1042]}],"changes":[{"code":"DEPARTMENT","action":"set","value":"SALES"}],"reason":"Posted to the wrong department","previewToken":"OLD..."}}', '{"status":"Error","code":"PreconditionFailed","nextStep":"preview again"}'));
        exit(true);
    end;

    /// <summary>Returns the overview contract chapter.</summary>
    /// <param name="Overview">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetOverview(var Overview: Text): Boolean
    begin
        Overview := DescriptionLbl + ' ' + PartialNotesLbl;
        exit(true);
    end;

    /// <summary>Returns the notes contract chapter.</summary>
    /// <param name="Notes">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetNotes(var Notes: Text): Boolean
    begin
        Notes := NotesLbl + ' ' + PartialNotesLbl + ' ' + PostingPeriodNotesLbl;
        exit(true);
    end;
}
