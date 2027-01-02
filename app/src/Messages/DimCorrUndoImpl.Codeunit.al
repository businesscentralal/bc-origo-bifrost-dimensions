namespace Origo.Bifrost.Dimensions;

using Microsoft.Finance.Dimension;
using Microsoft.Finance.Dimension.Correction;
using Origo.Bifrost;

/// <summary>
/// Dimensions.Correction.Undo: restores the Old Dimension Set ID, and the global and shortcut dimension code fields derived
/// from it, on every row a correction logged. It refuses, and writes nothing, when the correction is running or already
/// undone, when a later correction or posting changed a logged row, or when the old set now uses a blocked dimension.
/// The undo is logged as a new correction with Source "undo of (no.)", and the original gets Status Undone.
/// </summary>
codeunit 10076525 "Dim Corr Undo Impl ori" implements "Msg Interface ori", "Msg Discovery ori", "Msg Contract ori"
{
    Access = Internal;
    Permissions = tabledata "Dimension Corr. Setup ori" = r,
                  tabledata "Dimension Correction ori" = rm,
                  tabledata "Dim. Correction Line ori" = r,
                  tabledata Dimension = r,
                  tabledata "Dimension Value" = r,
                  tabledata "Dimension Set Entry" = r,
                  tabledata "Dim Correction Blocked Setup" = r,
                  tabledata "Dim. Corr. Blocked Dim. ori" = r;

    var
        Registry: Codeunit "Dim Target Registry ori";
        CorrectionNoTok: Label 'correctionNo', Locked = true;
        ReasonTok: Label 'reason', Locked = true;
        UndoSourceTok: Label 'undo of %1', Comment = '%1 = correction no.', Locked = true;
        DescriptionLbl: Label 'Undoes a dimension correction: restores the old dimension sets and the global and shortcut dimension fields on every logged row, and logs the undo as a new correction.', MaxLength = 250, Comment = 'is-IS=Afturkallar víddaleiðréttingu: setur gömlu víddarsettin og alvíddar- og flýtivíddarsvæðin aftur á allar skráðar línur og skráir afturköllunina sem nýja leiðréttingu.';
        KeywordsLbl: Label 'undo dimension correction, reverse correction, restore dimensions, roll back dimensions, correction log, dimension correction, posted documents, analysis views', Comment = 'is-IS=afturkalla víddaleiðréttingu, bakfæra leiðréttingu, endurheimta víddir, færa víddir til baka, leiðréttingarskrá, víddaleiðrétting, bókuð skjöl, greiningarsýnir';
        PostingPeriodNotesLbl: Label 'Rows with a non-empty posting date outside the allowed posting period are refused (PostingDateClosed in Preview; PreconditionFailed for Undo). Allow Posting From and Allow Posting To in General Ledger Setup define the inclusive range. If either bound is set for the current user in User Setup, that user range replaces the company range; an empty bound is open. Run recomputes this check, including background runs. Undo refuses the entire correction without writing if any logged row is outside the period. The refusal names the date, range and setup source. Open the period in General Ledger Setup or change the user range in User Setup before retrying, or correct only rows inside the period.', Comment = 'is-IS=Línum með bókunardagsetningu utan leyfilegs bókunartímabils er hafnað (PostingDateClosed í Preview; PreconditionFailed við afturköllun). Leyfa bókun frá og Leyfa bókun til í Uppsetning fjárhags skilgreina tímabilið með báðum endadögum. Ef annað hvort mark er sett fyrir núverandi notanda í Uppsetning notanda kemur tímabil notandans í stað tímabils fyrirtækisins; tómt mark er opið. Run endurmetur þessa athugun, einnig í bakgrunnskeyrslum. Afturköllun hafnar allri leiðréttingunni án breytinga ef einhver skráð lína er utan tímabilsins. Synjunin nefnir dagsetningu, tímabil og uppruna uppsetningar. Opnaðu tímabilið í Uppsetning fjárhags eða breyttu tímabili notandans í Uppsetning notanda áður en þú reynir aftur, eða leiðréttu aðeins línur innan tímabilsins.';
        NotesLbl: Label 'Submit to POST /queues with the correctionNo returned by Dimensions.Correction.Run. Every logged row must still have the logged New Dimension Set ID; a row changed by a later correction or posting blocks the undo and is listed in the refusal. Undo the later correction first, or correct the rows with Dimensions.Correction.Preview and Run. A Failed background correction can be undone; its completed batches are restored. The undo is itself a correction (Source "undo of <no>"), so it can be undone in turn.', Comment = 'is-IS=Sendu á POST /queues með correctionNo úr Dimensions.Correction.Run. Hver skráð lína verður enn að hafa skráða nýja víddarsettið; lína sem síðari leiðrétting eða bókun breytti hindrar afturköllun og er talin upp í synjuninni. Afturkallaðu síðari leiðréttinguna fyrst eða leiðréttu línurnar með Dimensions.Correction.Preview og Run. Hægt er að afturkalla bakgrunnsleiðréttingu sem mistókst; loknar lotur hennar eru endurheimtar. Afturköllunin er sjálf leiðrétting (Source "undo of <nr>") og því má afturkalla hana líka.';
        NoExpectedLbl: Label 'a positive whole number', Comment = 'is-IS=jákvæð heiltala';
        TextExpectedLbl: Label 'text', Comment = 'is-IS=texti';
        MissingNoLbl: Label 'correctionNo is missing.', Comment = 'is-IS=correctionNo vantar.';
        MissingNoNextLbl: Label 'Send correctionNo, the number returned by Dimensions.Correction.Run.', Comment = 'is-IS=Sendu correctionNo, númerið úr Dimensions.Correction.Run.';
        NoFormatLbl: Label 'correctionNo must be a positive whole number.', Comment = 'is-IS=correctionNo verður að vera jákvæð heiltala.';
        ReasonFormatLbl: Label 'reason must be text.', Comment = 'is-IS=reason verður að vera texti.';
        ReasonFormatNextLbl: Label 'Send reason as text.', Comment = 'is-IS=Sendu reason sem texta.';
        ReasonMissingLbl: Label 'reason is required by the dimension correction setup.', Comment = 'is-IS=reason er áskilið í uppsetningu víddaleiðréttinga.';
        ReasonMissingNextLbl: Label 'Send a reason; read requireReason with Dimensions.Setup.Get.', Comment = 'is-IS=Sendu ástæðu; lestu requireReason með Dimensions.Setup.Get.';
        NotFoundLbl: Label 'Correction %1 does not exist.', Comment = '%1 = correction no.; is-IS=Leiðrétting %1 er ekki til.';
        NotFoundNextLbl: Label 'Use the correctionNo returned by Dimensions.Correction.Run.', Comment = 'is-IS=Notaðu correctionNo úr Dimensions.Correction.Run.';
        RunningLbl: Label 'Correction %1 is still running.', Comment = '%1 = correction no.; is-IS=Leiðrétting %1 er enn í keyrslu.';
        RunningNextLbl: Label 'Wait until the correction is Completed or Failed, then undo it.', Comment = 'is-IS=Bíddu þar til leiðréttingunni er lokið eða hún mistekst og afturkallaðu hana þá.';
        UndoneLbl: Label 'Correction %1 is already undone.', Comment = '%1 = correction no.; is-IS=Leiðrétting %1 hefur þegar verið afturkölluð.';
        UndoneNextLbl: Label 'Nothing to do. To reapply it, undo the undo correction.', Comment = 'is-IS=Ekkert að gera. Til að setja hana aftur á skaltu afturkalla afturköllunina.';
        NoLinesLbl: Label 'Correction %1 has no logged rows to undo.', Comment = '%1 = correction no.; is-IS=Leiðrétting %1 hefur engar skráðar línur til að afturkalla.';
        NoLinesNextLbl: Label 'Nothing to do.', Comment = 'is-IS=Ekkert að gera.';
        ChangedLbl: Label '%1 logged rows of correction %2 were changed later and cannot be undone: %3', Comment = '%1 = row count, %2 = correction no., %3 = the rows; is-IS=%1 skráðum línum leiðréttingar %2 var breytt síðar og ekki er hægt að afturkalla þær: %3';
        ChangedRowLbl: Label '%1 %2 (current set %3, logged %4)', Comment = '%1 = table, %2 = key, %3 = current set, %4 = logged new set; is-IS=%1 %2 (núverandi sett %3, skráð %4)';
        MissingRowLbl: Label '%1 %2 (no longer exists)', Comment = '%1 = table, %2 = key; is-IS=%1 %2 (er ekki lengur til)';
        ClosedPeriodLbl: Label '%1 logged rows of correction %2 are outside the allowed posting period: %3', Comment = '%1 = row count, %2 = correction no., %3 = rows with date and range; is-IS=%1 skráðar línur leiðréttingar %2 eru utan leyfilegs bókunartímabils: %3';
        ClosedPeriodRowLbl: Label '%1 %2: %3', Comment = '%1 = table, %2 = key, %3 = posting-period refusal; is-IS=%1 %2: %3';
        MoreRowsLbl: Label 'and %1 more', Comment = '%1 = row count; is-IS=og %1 til viðbótar';
        ChangedNextLbl: Label 'Undo the later correction first, or correct the listed rows with Dimensions.Correction.Preview and Dimensions.Correction.Run.', Comment = 'is-IS=Afturkallaðu síðari leiðréttinguna fyrst eða leiðréttu línurnar sem eru taldar upp með Dimensions.Correction.Preview og Dimensions.Correction.Run.';
        BlockedLbl: Label 'The old dimension set uses a blocked dimension or value: %1.', Comment = '%1 = the blocked dimensions and values; is-IS=Gamla víddarsettið notar læsta vídd eða læst gildi: %1.';
        DimensionBlockedLbl: Label 'dimension %1 is blocked', Comment = '%1 = dimension code; is-IS=víddin %1 er læst';
        ValueBlockedLbl: Label 'value %2 of dimension %1 is blocked', Comment = '%1 = dimension code, %2 = value; is-IS=gildið %2 í víddinni %1 er læst';
        CorrectionBlockedLbl: Label 'The undo changes dimension %1, which is on the dimension correction blocked list (%2).', Comment = '%1 = dimension code, %2 = bifrost or microsoft; is-IS=Afturköllunin breytir víddinni %1, sem er á læstum lista víddaleiðréttinga (%2).';
        CorrectionBlockedNextLbl: Label 'Remove the dimension from the blocked list with Dimensions.Setup.Set (Bifrost list) or in Microsoft''s Dimension Correction setup, then undo again.', Comment = 'is-IS=Fjarlægðu víddina af læsta listanum með Dimensions.Setup.Set (Bifröst-listi) eða í uppsetningu Microsoft víddaleiðréttinga og afturkallaðu svo aftur.';
        BlockedNextLbl: Label 'Unblock the dimension or value in Business Central (Dimensions page), then undo again.', Comment = 'is-IS=Opnaðu víddina eða gildið í Business Central (síðan Víddir) og afturkallaðu svo aftur.';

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

    /// <summary>Validates the request and the logged rows, then restores the old sets and logs the undo.</summary>
    /// <param name="Argument">Request and response envelope.</param>
    procedure Execute(var Argument: Record "Message Argument ori")
    var
        Correction: Record "Dimension Correction ori";
        Writer: Codeunit "Dim Corr. Writer ori";
        RunRows: JsonArray;
        ChangedCodes: List of [Text];
        CorrectionNo: Integer;
        Reason: Text;
    begin
        if not ReadRequest(Argument, CorrectionNo, Reason) then
            exit;
        Correction.ReadIsolation := IsolationLevel::UpdLock;
        if not Correction.Get(CorrectionNo) then begin
            Argument.RespondWithError(Enum::"Bifrost Error Code ori"::RecordNotFound, StrSubstNo(NotFoundLbl, CorrectionNo), CorrectionNoTok, '', '', NotFoundNextLbl);
            exit;
        end;
        if not CheckStatus(Argument, Correction) then
            exit;
        if not CollectRows(Argument, Correction."Entry No.", RunRows, ChangedCodes) then
            exit;
        if not CheckBlocked(Argument, RunRows, ChangedCodes) then
            exit;
        Writer.Setup(RunRows, ChangedCodes, RunRows.Count(), CopyStr(Reason, 1, MaxStrLen(Correction.Reason)), CopyStr(StrSubstNo(UndoSourceTok, Correction."Entry No."), 1, MaxStrLen(Correction.Source)));
        Writer.Run();
        Correction.Status := Correction.Status::Undone;
        Correction.Modify(false);
        Argument.SetResponseJson(BuildResponse(Correction."Entry No.", Writer));
        Argument."Content Type" := Argument.GetContentTypeJson();
    end;

    local procedure ReadRequest(var Argument: Record "Message Argument ori"; var CorrectionNo: Integer; var Reason: Text): Boolean
    var
        Setup: Record "Dimension Corr. Setup ori";
        Check: Codeunit "Dim Request Check ori";
        Request: JsonObject;
        Token: JsonToken;
        ReasonIsValid: Boolean;
    begin
        Request := Argument.GetRequestJson();
        if not Request.Get(CorrectionNoTok, Token) then
            Argument.AddError(Enum::"Bifrost Error Code ori"::MissingParameter, MissingNoLbl, CorrectionNoTok, '', NoExpectedLbl, MissingNoNextLbl)
        else
            if not ReadPositiveInteger(Token, CorrectionNo) then
                Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, NoFormatLbl, CorrectionNoTok, Check.Received(Token), NoExpectedLbl, MissingNoNextLbl);
        ReasonIsValid := true;
        if Request.Get(ReasonTok, Token) then
            if not ReadString(Token, Reason) then begin
                ReasonIsValid := false;
                Reason := '';
                Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, ReasonFormatLbl, ReasonTok, Check.Received(Token), TextExpectedLbl, ReasonFormatNextLbl);
            end;
        Setup.ReadIsolation := IsolationLevel::ReadCommitted;
        Setup.GetOrDefault();
        if ReasonIsValid and Setup."Require Reason" and (DelChr(Reason, '<>', ' ') = '') then
            Argument.AddError(Enum::"Bifrost Error Code ori"::MissingParameter, ReasonMissingLbl, ReasonTok, '', TextExpectedLbl, ReasonMissingNextLbl);
        exit(Check.Finish(Argument));
    end;

    local procedure CheckStatus(var Argument: Record "Message Argument ori"; Correction: Record "Dimension Correction ori"): Boolean
    begin
        case Correction.Status of
            Correction.Status::Running:
                begin
                    Argument.RespondWithError(Enum::"Bifrost Error Code ori"::PreconditionFailed, StrSubstNo(RunningLbl, Correction."Entry No."), CorrectionNoTok, '', '', RunningNextLbl);
                    exit(false);
                end;
            Correction.Status::Undone:
                begin
                    Argument.RespondWithError(Enum::"Bifrost Error Code ori"::PreconditionFailed, StrSubstNo(UndoneLbl, Correction."Entry No."), CorrectionNoTok, '', '', UndoneNextLbl);
                    exit(false);
                end;
        end;
        exit(true);
    end;

    /// <summary>Builds the reversed run rows (new to old) of a correction, and refuses when a logged row changed or is gone.</summary>
    local procedure CollectRows(var Argument: Record "Message Argument ori"; CorrectionNo: Integer; var RunRows: JsonArray; var ChangedCodes: List of [Text]): Boolean
    var
        Line: Record "Dim. Correction Line ori";
        Engine: Codeunit "Dim Corr. Engine ori";
        RecRef: RecordRef;
        Conflicts: List of [Text];
        PeriodConflicts: List of [Text];
        PeriodMessage: Text;
        PeriodNextStep: Text;
        NextStep: Text;
        Refusal: Text;
        TableName: Text;
        CurrentSetId: Integer;
    begin
        Line.ReadIsolation := IsolationLevel::ReadCommitted;
        Line.SetRange("Correction No.", CorrectionNo);
        if not Line.FindSet() then begin
            Argument.RespondWithError(Enum::"Bifrost Error Code ori"::PreconditionFailed, StrSubstNo(NoLinesLbl, CorrectionNo), CorrectionNoTok, '', '', NoLinesNextLbl);
            exit(false);
        end;
        repeat
            TableName := Registry.NameOf(Line."Table No.");
            RecRef.Open(Line."Table No.");
            if not RecRef.GetBySystemId(Line."Record SystemId") then
                Conflicts.Add(StrSubstNo(MissingRowLbl, TableName, Line."Key Text"))
            else begin
                if not Engine.CheckPostingPeriod(RecRef, PostingDateFieldOf(Line."Table No."), PeriodMessage, PeriodNextStep) then begin
                    PeriodConflicts.Add(StrSubstNo(ClosedPeriodRowLbl, TableName, Line."Key Text", PeriodMessage));
                    NextStep := PeriodNextStep;
                end;
                CurrentSetId := RecRef.Field(FieldNumber(RecRef, 'Dimension Set ID')).Value();
                if CurrentSetId <> Line."New Dimension Set ID" then
                    Conflicts.Add(StrSubstNo(ChangedRowLbl, TableName, Line."Key Text", CurrentSetId, Line."New Dimension Set ID"))
                else begin
                    AddRunRow(RunRows, Line, TableName);
                    AddChangedCodes(Line."Old Dimension Set ID", Line."New Dimension Set ID", ChangedCodes);
                end;
            end;
            RecRef.Close();
        until Line.Next() = 0;
        if (Conflicts.Count() = 0) and (PeriodConflicts.Count() = 0) then
            exit(true);
        if Conflicts.Count() > 0 then begin
            Refusal := StrSubstNo(ChangedLbl, Conflicts.Count(), CorrectionNo, JoinRows(Conflicts));
            NextStep := NextStep + ' ' + ChangedNextLbl;
        end;
        if PeriodConflicts.Count() > 0 then
            Refusal := Refusal + ' ' + StrSubstNo(ClosedPeriodLbl, PeriodConflicts.Count(), CorrectionNo, JoinRows(PeriodConflicts));
        Argument.RespondWithError(Enum::"Bifrost Error Code ori"::PreconditionFailed, Refusal.Trim(), CorrectionNoTok, '', '', NextStep.Trim());
        exit(false);
    end;

    local procedure AddRunRow(var RunRows: JsonArray; Line: Record "Dim. Correction Line ori"; TableName: Text)
    var
        RunRow: JsonObject;
    begin
        RunRow.Add('tableNo', Line."Table No.");
        RunRow.Add('table', TableName);
        RunRow.Add('systemId', Format(Line."Record SystemId", 0, 9));
        RunRow.Add('key', Line."Key Text");
        RunRow.Add('oldSetId', Line."New Dimension Set ID");
        RunRow.Add('newSetId', Line."Old Dimension Set ID");
        RunRows.Add(RunRow);
    end;

    /// <summary>Adds the dimension codes whose value differs between two sets.</summary>
    local procedure AddChangedCodes(OldSetId: Integer; NewSetId: Integer; var ChangedCodes: List of [Text])
    var
        SetEntry: Record "Dimension Set Entry";
        OtherEntry: Record "Dimension Set Entry";
    begin
        SetEntry.SetRange("Dimension Set ID", OldSetId);
        if SetEntry.FindSet() then
            repeat
                if not OtherEntry.Get(NewSetId, SetEntry."Dimension Code") or (OtherEntry."Dimension Value Code" <> SetEntry."Dimension Value Code") then
                    AddCode(SetEntry."Dimension Code", ChangedCodes);
            until SetEntry.Next() = 0;
        SetEntry.SetRange("Dimension Set ID", NewSetId);
        if SetEntry.FindSet() then
            repeat
                if not OtherEntry.Get(OldSetId, SetEntry."Dimension Code") then
                    AddCode(SetEntry."Dimension Code", ChangedCodes);
            until SetEntry.Next() = 0;
    end;

    local procedure AddCode(DimensionCode: Code[20]; var ChangedCodes: List of [Text])
    begin
        if not ChangedCodes.Contains(DimensionCode) then
            ChangedCodes.Add(DimensionCode);
    end;

    /// <summary>Refuses when a changed dimension is on a correction blocked list, or a dimension or value of a restored set is blocked; each kind has its own message and next step.</summary>
    local procedure CheckBlocked(var Argument: Record "Message Argument ori"; RunRows: JsonArray; ChangedCodes: List of [Text]): Boolean
    var
        Dimension: Record Dimension;
        DimensionValue: Record "Dimension Value";
        SetEntry: Record "Dimension Set Entry";
        BlockedDim: Record "Dim. Corr. Blocked Dim. ori";
        MicrosoftBlocked: Record "Dim Correction Blocked Setup";
        Item: JsonToken;
        SetIds: List of [Integer];
        SetFindings: List of [Text];
        ListFindings: List of [Text];
        SetId: Integer;
        DimensionCode: Text;
        ErrorText: Text;
        NextStep: Text;
    begin
        foreach DimensionCode in ChangedCodes do begin
            if BlockedDim.Get(CopyStr(DimensionCode, 1, MaxStrLen(BlockedDim."Dimension Code"))) then
                AddFinding(ListFindings, StrSubstNo(CorrectionBlockedLbl, DimensionCode, 'bifrost'));
            if MicrosoftBlocked.Get(CopyStr(DimensionCode, 1, MaxStrLen(MicrosoftBlocked."Dimension Code"))) then
                AddFinding(ListFindings, StrSubstNo(CorrectionBlockedLbl, DimensionCode, 'microsoft'));
        end;
        foreach Item in RunRows do begin
            SetId := Item.AsObject().GetInteger('newSetId');
            if not SetIds.Contains(SetId) then
                SetIds.Add(SetId);
        end;
        foreach SetId in SetIds do begin
            SetEntry.SetRange("Dimension Set ID", SetId);
            if SetEntry.FindSet() then
                repeat
                    if Dimension.Get(SetEntry."Dimension Code") then
                        if Dimension.Blocked then
                            AddFinding(SetFindings, StrSubstNo(DimensionBlockedLbl, Dimension.Code));
                    if DimensionValue.Get(SetEntry."Dimension Code", SetEntry."Dimension Value Code") then
                        if DimensionValue.Blocked then
                            AddFinding(SetFindings, StrSubstNo(ValueBlockedLbl, DimensionValue."Dimension Code", DimensionValue.Code));
                until SetEntry.Next() = 0;
        end;
        if (ListFindings.Count() = 0) and (SetFindings.Count() = 0) then
            exit(true);
        foreach DimensionCode in ListFindings do
            AppendSentence(ErrorText, DimensionCode);
        if ListFindings.Count() > 0 then
            AppendSentence(NextStep, CorrectionBlockedNextLbl);
        if SetFindings.Count() > 0 then begin
            AppendSentence(ErrorText, StrSubstNo(BlockedLbl, JoinRows(SetFindings)));
            AppendSentence(NextStep, BlockedNextLbl);
        end;
        Argument.RespondWithError(Enum::"Bifrost Error Code ori"::PreconditionFailed, ErrorText, CorrectionNoTok, '', '', NextStep);
        exit(false);
    end;

    local procedure AppendSentence(var Target: Text; Sentence: Text)
    begin
        if Target <> '' then
            Target += ' ';
        Target += Sentence;
    end;

    local procedure AddFinding(var Findings: List of [Text]; Finding: Text)
    begin
        if not Findings.Contains(Finding) then
            Findings.Add(Finding);
    end;

    local procedure JoinRows(Rows: List of [Text]) Result: Text
    var
        Index: Integer;
    begin
        for Index := 1 to Rows.Count() do
            if Index <= 20 then begin
                if Result <> '' then
                    Result += '; ';
                Result += Rows.Get(Index);
            end;
        if Rows.Count() > 20 then
            Result += '; ' + StrSubstNo(MoreRowsLbl, Rows.Count() - 20);
    end;

    local procedure PostingDateFieldOf(TableNo: Integer): Text
    var
        Descriptor: JsonObject;
        Token: JsonToken;
        Ordinal: Integer;
    begin
        foreach Ordinal in Enum::"Dim. Correction Target ori".Ordinals() do begin
            Descriptor := Registry.Describe(Enum::"Dim. Correction Target ori".FromInteger(Ordinal));
            if Descriptor.Get('tableNo', Token) then
                if Token.AsValue().AsInteger() = TableNo then
                    exit(Descriptor.GetText('postingDateField'));
            if Descriptor.Get('lineTableNo', Token) then
                if Token.AsValue().AsInteger() = TableNo then
                    exit(Descriptor.GetText('postingDateField'));
        end;
        exit('');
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

    local procedure ReadPositiveInteger(Token: JsonToken; var Value: Integer): Boolean
    var
        Serialized: Text;
    begin
        if not Token.IsValue() then
            exit(false);
        Token.WriteTo(Serialized);
        if not Evaluate(Value, Serialized) then
            exit(false);
        exit(Value > 0);
    end;

    local procedure ReadString(Token: JsonToken; var Value: Text): Boolean
    var
        Serialized: Text;
    begin
        if not Token.IsValue() then
            exit(false);
        Token.WriteTo(Serialized);
        if CopyStr(Serialized, 1, 1) <> '"' then
            exit(false);
        Value := Token.AsValue().AsText();
        exit(true);
    end;

    local procedure BuildResponse(UndoneNo: Integer; var Writer: Codeunit "Dim Corr. Writer ori") Response: JsonObject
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
        Response.Add('correctionNo', Writer.GetCorrectionNo());
        Response.Add('undoneCorrectionNo', UndoneNo);
        Response.Add('rowCount', Written);
        Response.Add('totals', Totals);
        Response.Add('analysisViews', Views);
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
        Parameters.Add(Contracts.Parameter(CorrectionNoTok, 'integer', true, 'The correctionNo returned by Dimensions.Correction.Run (the entry number of the correction log).'));
        Parameters.Add(Contracts.Parameter(ReasonTok, 'string', false, 'Why the correction is undone; stored on the undo correction. Required when the setup has requireReason true (Dimensions.Setup.Get).'));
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
        Fields.Add(Contracts.ResponseField('status', 'string', 'Success.'));
        Fields.Add(Contracts.ResponseField('correctionNo', 'integer', 'The entry number of the new correction that logs the undo (Source "undo of <no>"); it can be undone in turn.'));
        Fields.Add(Contracts.ResponseField('undoneCorrectionNo', 'integer', 'The correction that was undone; its Status is now Undone.'));
        Fields.Add(Contracts.ResponseField('rowCount', 'integer', 'Rows restored.'));
        TotalChildren.Add(Contracts.ResponseField('table', 'string', 'Registry name; document lines carry the name plus Line.'));
        TotalChildren.Add(Contracts.ResponseField('rows', 'integer', 'Rows restored in the table.'));
        Field := Contracts.ResponseField('totals', 'array', 'Rows restored per table.');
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
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::MissingParameter, 'correctionNo is missing, or reason is missing while the setup requires it.', 'Send the missing parameter; read requireReason with Dimensions.Setup.Get.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, 'correctionNo is not a positive whole number, or reason is not text.', 'Send correctionNo as a number and reason as text.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::RecordNotFound, 'The correction does not exist.', 'Use the correctionNo returned by Dimensions.Correction.Run.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::PreconditionFailed, 'The correction is Running or already Undone, has no logged rows, a logged row was changed later or no longer exists (the rows are listed), a logged posting date is outside the allowed posting period, the undo changes a dimension on a correction blocked list (bifrost or microsoft), or the old set uses a blocked dimension or value. Nothing was written.', 'Follow nextStep: open the posting period in General Ledger Setup or change the user range in User Setup; wait; undo the later correction first or correct the rows with Dimensions.Correction.Preview and Run; remove the dimension from the blocked list with Dimensions.Setup.Set (or Microsoft''s Dimension Correction setup) and undo again; or unblock the dimension or value in Business Central and undo again.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::BusinessCentralError, 'A row failed while writing; the message names the table and key. Everything was rolled back and no log entry remains.', 'Fix the named row and try again.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::UnknownParameter, 'The request data has a key that this type does not declare, also with strict false. Nothing was executed. parameter names the key; with two or more unknown keys the code is the same and errors[] lists each one.', 'Remove the key or use the declared name; see the parameters chapter.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::MultipleErrors, 'Two or more request values are wrong. Every problem is listed in errors[] with its parameter path (for example changes[1].action), the value received and what was expected.', 'Fix every listed parameter and send the request again.'));
        exit(true);
    end;

    /// <summary>Returns the effect contract chapter.</summary>
    /// <param name="Effect">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetEffect(var Effect: JsonObject): Boolean
    begin
        Effect.Add('effect', 'write');
        Effect.Add('changes', 'Restores the logged Old Dimension Set ID and the Global and Shortcut Dimension code fields derived from it on every logged row, rebuilds affected analysis views, logs the undo as a new correction and sets the original to Undone. Never changes amounts, accounts, dates or document numbers.');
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
        Related.Add(Contracts.RelatedEntry('Dimensions.Correction.Run', 'Returns the correctionNo that Undo takes.'));
        Related.Add(Contracts.RelatedEntry('Dimensions.Correction.Preview', 'Correct rows that cannot be undone.'));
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
        Examples.Add(Contracts.Example('Undo correction 12', '{"type":"Dimensions.Correction.Undo","data":{"correctionNo":12,"reason":"Wrong department"}}', '{"status":"Success","correctionNo":13,"undoneCorrectionNo":12,"rowCount":3,"totals":[{"table":"G/L Entry","rows":1},{"table":"Sales Invoice","rows":1},{"table":"Sales Invoice Line","rows":1}],"analysisViews":[]}'));
        Examples.Add(Contracts.Example('A later correction blocks the undo', '{"type":"Dimensions.Correction.Undo","data":{"correctionNo":12,"reason":"r"}}', '{"status":"Error","code":"PreconditionFailed","message":"1 logged rows of correction 12 were changed later and cannot be undone: G/L Entry {\"Entry No.\":1042} (current set 31, logged 30)","nextStep":"Undo the later correction first, or correct the listed rows with Dimensions.Correction.Preview and Dimensions.Correction.Run."}'));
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
        Notes := NotesLbl + ' ' + PostingPeriodNotesLbl;
        exit(true);
    end;
}
