namespace Origo.Bifrost.Dimensions;

using Origo.Bifrost;

/// <summary>
/// Dimensions.Correction.Preview: computes what a dimension correction would do and whether it is allowed, without
/// writing business data. Only Dimension Set records may be created, which is not business data.
/// </summary>
codeunit 10076500 "Dim Corr Preview Impl ori" implements "Msg Interface ori", "Msg Discovery ori", "Msg Contract ori"
{
    Access = Internal;
    Permissions = tabledata "Dimension Corr. Setup ori" = r;

    var
        Engine: Codeunit "Dim Corr. Engine ori";
        Registry: Codeunit "Dim Target Registry ori";
        PartialParameterLbl: Label 'Default false. A documentNo selection is refused as a whole when any row is refused. Set true to write only the ok rows. entryNos selections keep per-row behaviour.', Comment = 'is-IS=Sjálfgefið false. Vali eftir documentNo er hafnað í heild ef einhverri línu er hafnað. Settu true til að skrifa aðeins samþykktar línur. Val eftir entryNos heldur hegðun fyrir hverja línu.';
        PartialNotesLbl: Label 'For documentNo selections, any refused row refuses the whole document by default. Preview returns documentRefused and documents with status and refusedRows (table, key, reason). Run returns PreconditionFailed before writing or logging any document in the request. Fix the cause, or send allowPartial: true to write only ok rows. Send the same allowPartial in Preview and Run: it is part of previewToken. entryNos selections keep per-row behaviour. The same validation runs before scheduling and before background writes.', Comment = 'is-IS=Við val eftir documentNo er öllu skjalinu sjálfgefið hafnað ef einhverri línu er hafnað. Preview skilar documentRefused og documents með status og refusedRows (tafla, lykill, ástæða). Run skilar PreconditionFailed áður en nokkurt skjal í beiðninni er skrifað eða skráð. Lagaðu orsökina eða sendu allowPartial: true til að skrifa aðeins samþykktar línur. Sendu sama allowPartial í Preview og Run: það er hluti af previewToken. Val eftir entryNos heldur hegðun fyrir hverja línu. Sama athugun fer fram fyrir tímasetningu og áður en skrifað er í bakgrunni.';
        Selection: JsonArray;
        Changes: JsonArray;
        MaxRows: Integer;
        ReasonText: Text;
        AllowPartial: Boolean;
        DescriptionLbl: Label 'Previews a dimension correction on posted entries and documents: cascade, validation, new dimension sets and a preview token. Nothing is corrected.', MaxLength = 250, Comment = 'is-IS=Forskoðar víddaleiðréttingu á bókuðum færslum og skjölum: dreifingu, sannprófun, ný víddarsett og forskoðunarlykil. Engu er breytt.';
        KeywordsLbl: Label 'dimension correction preview, correct dimensions, change department, remove dimension, posted documents, validation, cascade, preview token', Comment = 'is-IS=forskoðun víddaleiðréttingar, leiðrétta víddir, breyta deild, fjarlægja vídd, bókuð skjöl, sannprófun, dreifing, forskoðunarlykill, víddaleiðrétting';
        PostingPeriodNotesLbl: Label 'Rows with a non-empty posting date outside the allowed posting period are refused (PostingDateClosed in Preview; PreconditionFailed for Undo). Allow Posting From and Allow Posting To in General Ledger Setup define the inclusive range. If either bound is set for the current user in User Setup, that user range replaces the company range; an empty bound is open. Run recomputes this check, including background runs. Undo refuses the entire correction without writing if any logged row is outside the period. The refusal names the date, range and setup source. Open the period in General Ledger Setup or change the user range in User Setup before retrying, or correct only rows inside the period.', Comment = 'is-IS=Línum með bókunardagsetningu utan leyfilegs bókunartímabils er hafnað (PostingDateClosed í Preview; PreconditionFailed við afturköllun). Leyfa bókun frá og Leyfa bókun til í Uppsetning fjárhags skilgreina tímabilið með báðum endadögum. Ef annað hvort mark er sett fyrir núverandi notanda í Uppsetning notanda kemur tímabil notandans í stað tímabils fyrirtækisins; tómt mark er opið. Run endurmetur þessa athugun, einnig í bakgrunnskeyrslum. Afturköllun hafnar allri leiðréttingunni án breytinga ef einhver skráð lína er utan tímabilsins. Synjunin nefnir dagsetningu, tímabil og uppruna uppsetningar. Opnaðu tímabilið í Uppsetning fjárhags eða breyttu tímabili notandans í Uppsetning notanda áður en þú reynir aftur, eða leiðréttu aðeins línur innan tímabilsins.';
        NotesLbl: Label 'Submit to POST /queues. Nothing is corrected: only Dimension Set records may be created. A header selection cascades to its lines and, for a documentNo selection, to the ledger entries of that document, only where their dimension set equals the header''s original set; others are skipped with reason "own dimensions". reason is required when the setup says so (Dimensions.Setup.Get). The previewToken is a hash of the selection, the changes and every row''s Dimension Set ID and expires after 30 minutes; above maxRows (default 5000) the call is refused.', Comment = 'is-IS=Sendist á POST /queues. Engu er leiðrétt: aðeins víddarsett geta orðið til. Val á hausi dreifist á línur hans og, við val á documentNo, á færslur skjalsins, aðeins þar sem víddarsettið er það sama og upprunalegt sett hauss; aðrar eru sniðgengnar með ástæðunni "own dimensions". reason er skylda ef uppsetningin krefst þess (Dimensions.Setup.Get). previewToken er hakk af valinu, breytingunum og víddarsetti hverrar línu og rennur út eftir 30 mínútur; yfir maxRows (sjálfgefið 5000) er kallinu hafnað.';
        SelectionMissingLbl: Label 'selection is missing.', Comment = 'is-IS=selection vantar.';
        SelectionNextLbl: Label 'Send selection as an array of {target, entryNos} and/or {documentNo, target}.', Comment = 'is-IS=Sendu selection sem fylki af {target, entryNos} og/eða {documentNo, target}.';
        SelectionItemLbl: Label 'Each selection item needs target with entryNos, or documentNo; target must be a supported table.', Comment = 'is-IS=Hvert val þarf target með entryNos, eða documentNo; target verður að vera studd tafla.';
        SelectionItemNextLbl: Label 'Send {target, entryNos} or {documentNo, target}, using the registry names from Dimensions.Entries.Find.', Comment = 'is-IS=Sendu {target, entryNos} eða {documentNo, target} með heitum úr skránni í Dimensions.Entries.Find.';
        MaxRowsExpectedLbl: Label 'a whole number from 1 to 100000', Comment = 'is-IS=heiltala frá 1 til 100000';
        TextExpectedLbl: Label 'text', Comment = 'is-IS=texti';
        ArrayExpectedLbl: Label 'an array', Comment = 'is-IS=fylki';
        ObjectExpectedLbl: Label 'an object', Comment = 'is-IS=hlutur';
        SelectionExpectedLbl: Label '{target, entryNos} or {documentNo, target}', Comment = 'is-IS={target, entryNos} eða {documentNo, target}';
        ChangeExpectedLbl: Label '{code, action: "set"|"remove", value}', Comment = 'is-IS={code, action: "set"|"remove", value}';
        DimensionCodeExpectedLbl: Label 'a dimension code', Comment = 'is-IS=víddarkóði';
        ActionExpectedLbl: Label '"set" or "remove"', Comment = 'is-IS="set" eða "remove"';
        ValueExpectedLbl: Label 'a dimension value code', Comment = 'is-IS=víddargildiskóði';
        ChangesMissingLbl: Label 'changes is missing.', Comment = 'is-IS=changes vantar.';
        ChangesNextLbl: Label 'Send changes as an array of {code, action: "set"|"remove", value}.', Comment = 'is-IS=Sendu changes sem fylki af {code, action: "set"|"remove", value}.';
        ChangeItemLbl: Label 'Each change needs code, action "set" or "remove", and a value when the action is set.', Comment = 'is-IS=Hver breyting þarf code, action "set" eða "remove", og value ef action er set.';
        ChangeItemNextLbl: Label 'Send {code, action: "set", value} to replace or add a value, or {code, action: "remove"} to delete the dimension.', Comment = 'is-IS=Sendu {code, action: "set", value} til að skipta um eða bæta við gildi, eða {code, action: "remove"} til að eyða víddinni.';
        ReasonMissingLbl: Label 'reason is required by the dimension correction setup.', Comment = 'is-IS=Uppsetning víddaleiðréttinga krefst reason.';
        ReasonNextLbl: Label 'Send reason as text, or turn requireReason off with Dimensions.Setup.Set.', Comment = 'is-IS=Sendu reason sem texta, eða slökktu á requireReason með Dimensions.Setup.Set.';
        FormatLbl: Label '%1 has the wrong type.', Comment = '%1 = parameter name; is-IS=%1 er af röngu tagi.';
        FormatNextLbl: Label 'Send arrays for selection, changes and entryNos, text for reason, a whole number for maxRows and a boolean for allowPartial.', Comment = 'is-IS=Sendu fylki fyrir selection, changes og entryNos, texta fyrir reason, heiltölu fyrir maxRows og boole-gildi fyrir allowPartial.';
        MaxRowsLbl: Label 'maxRows must be a whole number from 1 to 100000.', Comment = 'is-IS=maxRows verður að vera heiltala frá 1 til 100000.';
        MaxRowsNextLbl: Label 'Send maxRows between 1 and 100000, or omit it for 5000.', Comment = 'is-IS=Sendu maxRows á bilinu 1 til 100000, eða slepptu því fyrir 5000.';
        TooManyLbl: Label 'The selection has more than %1 rows.', Comment = '%1 = maxRows; is-IS=Valið inniheldur fleiri en %1 línur.';
        TooManyNextLbl: Label 'narrow the selection', Comment = 'is-IS=þrengdu valið';

    /// <summary>Reports availability.</summary>
    procedure IsEnabled(): Boolean
    begin
        exit(true);
    end;

    /// <summary>No Foundation record filter is used.</summary>
    procedure GetFilterTableNo(): Integer
    begin
        exit(0);
    end;

    /// <summary>Returns localized help.</summary>
    procedure GetDescription(): Text[250]
    begin
        exit(DescriptionLbl);
    end;

    /// <summary>Declares the read direction.</summary>
    procedure GetMessageDirection(): Enum "Msg Direction ori"
    begin
        exit(Enum::"Msg Direction ori"::Outbound);
    end;

    /// <summary>Returns localized search text.</summary>
    procedure GetKeywords(): Text
    begin
        exit(KeywordsLbl);
    end;

    /// <summary>Returns localized selection help.</summary>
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

    /// <summary>Validates the request and fills the response, or answers with a typed error.</summary>
    /// <param name="Argument">Request and response envelope.</param>
    procedure Execute(var Argument: Record "Message Argument ori")
    var
        Check: Codeunit "Dim Request Check ori";
        Response: JsonObject;
    begin
        ReadAll(Argument);
        ReadMaxRowsParameter(Argument);
        if not Check.Finish(Argument) then
            exit;
        Engine.SetAllowPartial(AllowPartial);
        if not Engine.Preview(Selection, Changes, MaxRows, Response) then begin
            Argument.RespondWithError(Enum::"Bifrost Error Code ori"::InvalidParameter, StrSubstNo(TooManyLbl, MaxRows), 'selection', '', '', TooManyNextLbl);
            exit;
        end;
        Response.Add('status', 'Success');
        Argument.SetResponseJson(Response);
        Argument."Content Type" := Argument.GetContentTypeJson();
    end;

    local procedure ReadMaxRowsParameter(var Argument: Record "Message Argument ori")
    var
        Check: Codeunit "Dim Request Check ori";
        Request: JsonObject;
        Token: JsonToken;
    begin
        MaxRows := 5000;
        Request := Argument.GetRequestJson();
        if Request.Get('maxRows', Token) then
            if not ReadMaxRows(Token) then begin
                MaxRows := 5000;
                Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, MaxRowsLbl, 'maxRows', Check.Received(Token), MaxRowsExpectedLbl, MaxRowsNextLbl);
            end;
    end;

    /// <summary>Returns what ReadRequest parsed, so Dimensions.Correction.Run reads the same request the same way.</summary>
    /// <param name="SelectionOut">The normalized selection.</param>
    /// <param name="ChangesOut">The normalized changes.</param>
    /// <param name="ReasonOut">The reason text, empty when none was sent.</param>
    procedure GetParsed(var SelectionOut: JsonArray; var ChangesOut: JsonArray; var ReasonOut: Text)
    begin
        SelectionOut := Selection;
        ChangesOut := Changes;
        ReasonOut := ReasonText;
    end;

    /// <summary>Returns whether the validated request permits partially corrected documents.</summary>
    /// <returns>True only when allowPartial was explicitly true.</returns>
    procedure GetAllowPartial(): Boolean
    begin
        exit(AllowPartial);
    end;

    /// <summary>Validates the request parameters shared by Preview and Run; answers every problem at once.</summary>
    /// <param name="Argument">Request and response envelope.</param>
    /// <returns>True when selection, changes and reason are valid.</returns>
    procedure ReadRequest(var Argument: Record "Message Argument ori"): Boolean
    var
        Check: Codeunit "Dim Request Check ori";
    begin
        ReadAll(Argument);
        exit(Check.Finish(Argument));
    end;

    /// <summary>Collects every problem of the shared request parameters in the error collection of the argument, without answering.</summary>
    /// <param name="Argument">Request and response envelope.</param>
    procedure CollectRequest(var Argument: Record "Message Argument ori")
    begin
        ReadAll(Argument);
    end;

    local procedure ReadAll(var Argument: Record "Message Argument ori")
    var
        Setup: Record "Dimension Corr. Setup ori";
        Check: Codeunit "Dim Request Check ori";
        Request: JsonObject;
        Token: JsonToken;
        Reason: Text;
        Serialized: Text;
        ReasonIsValid: Boolean;
    begin
        AllowPartial := false;
        Request := Argument.GetRequestJson();
        if Request.Get('allowPartial', Token) then begin
            Token.WriteTo(Serialized);
            if not (Serialized in ['true', 'false']) then
                Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, StrSubstNo(FormatLbl, 'allowPartial'), 'allowPartial', Check.Received(Token), 'true | false', FormatNextLbl)
            else
                AllowPartial := Token.AsValue().AsBoolean();
        end;
        if not Request.Get('selection', Token) then
            Argument.AddError(Enum::"Bifrost Error Code ori"::MissingParameter, SelectionMissingLbl, 'selection', '', ArrayExpectedLbl, SelectionNextLbl)
        else
            if not Token.IsArray() then
                Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, StrSubstNo(FormatLbl, 'selection'), 'selection', Check.Received(Token), ArrayExpectedLbl, FormatNextLbl)
            else
                ReadSelection(Argument, Token.AsArray());
        if not Request.Get('changes', Token) then
            Argument.AddError(Enum::"Bifrost Error Code ori"::MissingParameter, ChangesMissingLbl, 'changes', '', ArrayExpectedLbl, ChangesNextLbl)
        else
            if not Token.IsArray() then
                Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, StrSubstNo(FormatLbl, 'changes'), 'changes', Check.Received(Token), ArrayExpectedLbl, FormatNextLbl)
            else
                ReadChanges(Argument, Token.AsArray());
        ReasonIsValid := true;
        if Request.Get('reason', Token) then
            if not ReadString(Token, Reason) then begin
                ReasonIsValid := false;
                Reason := '';
                Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, StrSubstNo(FormatLbl, 'reason'), 'reason', Check.Received(Token), TextExpectedLbl, FormatNextLbl);
            end;
        ReasonText := Reason;
        Setup.ReadIsolation := IsolationLevel::ReadCommitted;
        Setup.GetOrDefault();
        if ReasonIsValid and Setup."Require Reason" and (DelChr(Reason, '<>', ' ') = '') then
            Argument.AddError(Enum::"Bifrost Error Code ori"::MissingParameter, ReasonMissingLbl, 'reason', '', TextExpectedLbl, ReasonNextLbl);
    end;

    local procedure ReadSelection(var Argument: Record "Message Argument ori"; Items: JsonArray)
    var
        Check: Codeunit "Dim Request Check ori";
        Item: JsonToken;
        Entry: JsonObject;
        Token: JsonToken;
        Keys: JsonToken;
        Target: Enum "Dim. Correction Target ori";
        TargetName: Text;
        DocumentNo: Text;
        Normalized: JsonObject;
        KeyItem: JsonToken;
        NormalizedKeys: JsonArray;
        Serialized: Text;
        Index: Integer;
        KeyIndex: Integer;
        Path: Text;
        KeyText: Text;
        ItemIsValid: Boolean;
        TargetIsKnown: Boolean;
        KeyIsNumeric: Boolean;
        SelectionPathLbl: Label 'selection[%1]', Locked = true;
        SelectionEntryPathLbl: Label '%1.entryNos[%2]', Locked = true;
    begin
        if Items.Count() = 0 then begin
            Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, SelectionItemLbl, 'selection', '[]', SelectionExpectedLbl, SelectionItemNextLbl);
            exit;
        end;
        foreach Item in Items do begin
            Index += 1;
            Path := StrSubstNo(SelectionPathLbl, Index);
            Clear(Normalized);
            Clear(NormalizedKeys);
            TargetName := '';
            DocumentNo := '';
            ItemIsValid := true;
            TargetIsKnown := false;
            if not Item.IsObject() then
                Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, StrSubstNo(FormatLbl, Path), Path, Check.Received(Item), ObjectExpectedLbl, FormatNextLbl)
            else begin
                Entry := Item.AsObject();
                if Entry.Get('target', Token) then
                    if not ReadString(Token, TargetName) then begin
                        ItemIsValid := false;
                        TargetName := '';
                        Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, StrSubstNo(FormatLbl, Path + '.target'), Path + '.target', Check.Received(Token), TextExpectedLbl, FormatNextLbl);
                    end;
                if Entry.Get('documentNo', Token) then
                    if not ReadString(Token, DocumentNo) then begin
                        ItemIsValid := false;
                        DocumentNo := '';
                        Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, StrSubstNo(FormatLbl, Path + '.documentNo'), Path + '.documentNo', Check.Received(Token), TextExpectedLbl, FormatNextLbl);
                    end;
                if TargetName <> '' then
                    if not Registry.FindTarget(TargetName, Target) then begin
                        ItemIsValid := false;
                        Check.AddUnknownTarget(Argument, Path + '.target', TargetName);
                    end else
                        TargetIsKnown := true;
                if TargetName <> '' then
                    Normalized.Add('target', TargetName);
                if DocumentNo <> '' then
                    Normalized.Add('documentNo', DocumentNo);
                if Entry.Get('entryNos', Keys) then begin
                    // AL evaluates every part of a boolean expression, so the type is checked on its own before AsArray().
                    if not Keys.IsArray() then begin
                        ItemIsValid := false;
                        Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, StrSubstNo(FormatLbl, Path + '.entryNos'), Path + '.entryNos', Check.Received(Keys), ArrayExpectedLbl, FormatNextLbl);
                    end else
                        if (TargetName = '') or (Keys.AsArray().Count() = 0) then begin
                            ItemIsValid := false;
                            Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, SelectionItemLbl, Path + '.entryNos', Check.Received(Keys), SelectionExpectedLbl, SelectionItemNextLbl);
                        end else begin
                            KeyIndex := 0;
                            if TargetIsKnown then
                                KeyIsNumeric := Registry.HasNumericKey(Target);
                            foreach KeyItem in Keys.AsArray() do begin
                                KeyIndex += 1;
                                if not Check.IsKeyValue(KeyItem) then begin
                                    ItemIsValid := false;
                                    Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, SelectionItemLbl, StrSubstNo(SelectionEntryPathLbl, Path, KeyIndex), Check.Received(KeyItem), SelectionExpectedLbl, SelectionItemNextLbl);
                                end else begin
                                    KeyItem.WriteTo(Serialized);
                                    if CopyStr(Serialized, 1, 1) = '"' then
                                        KeyText := KeyItem.AsValue().AsText()
                                    else
                                        KeyText := Serialized;
                                    NormalizedKeys.Add(KeyText);
                                    if TargetIsKnown then
                                        if not CheckKey(Argument, Target, KeyIsNumeric, KeyItem, KeyText, StrSubstNo(SelectionEntryPathLbl, Path, KeyIndex)) then
                                            ItemIsValid := false;
                                end;
                            end;
                            Normalized.Add('entryNos', NormalizedKeys);
                        end;
                end else
                    if (DocumentNo = '') and ItemIsValid then begin
                        ItemIsValid := false;
                        Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, SelectionItemLbl, Path, Check.Received(Item), SelectionExpectedLbl, SelectionItemNextLbl);
                    end;
                if ItemIsValid then
                    Selection.Add(Normalized);
            end;
        end;
    end;

    local procedure CheckKey(var Argument: Record "Message Argument ori"; Target: Enum "Dim. Correction Target ori"; KeyIsNumeric: Boolean; KeyItem: JsonToken; KeyText: Text; Path: Text): Boolean
    var
        Check: Codeunit "Dim Request Check ori";
        Number: Integer;
        NotFinished: Boolean;
    begin
        if KeyIsNumeric and not Check.ReadWholeNumber(KeyText, Number) then begin
            Check.AddKeyFormat(Argument, Path, KeyItem, Format(Target));
            exit(false);
        end;
        if Engine.KeyExists(Target, KeyText, NotFinished) then
            exit(true);
        Check.AddUnknownKey(Argument, Path, KeyItem, Format(Target), NotFinished);
        exit(false);
    end;

    local procedure ReadChanges(var Argument: Record "Message Argument ori"; Items: JsonArray)
    var
        Check: Codeunit "Dim Request Check ori";
        Item: JsonToken;
        Entry: JsonObject;
        Token: JsonToken;
        Normalized: JsonObject;
        CodeText: Text;
        ActionText: Text;
        ValueText: Text;
        Index: Integer;
        Path: Text;
        ItemIsValid: Boolean;
        ChangePathLbl: Label 'changes[%1]', Locked = true;
    begin
        if Items.Count() = 0 then begin
            Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, ChangeItemLbl, 'changes', '[]', ChangeExpectedLbl, ChangeItemNextLbl);
            exit;
        end;
        foreach Item in Items do begin
            Index += 1;
            Path := StrSubstNo(ChangePathLbl, Index);
            Clear(Normalized);
            CodeText := '';
            ActionText := '';
            ValueText := '';
            ItemIsValid := true;
            if not Item.IsObject() then
                Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, StrSubstNo(FormatLbl, Path), Path, Check.Received(Item), ObjectExpectedLbl, FormatNextLbl)
            else begin
                Entry := Item.AsObject();
                if not (Entry.Get('code', Token) and ReadString(Token, CodeText) and (CodeText <> '')) then begin
                    ItemIsValid := false;
                    if not Entry.Get('code', Token) then
                        Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, ChangeItemLbl, Path + '.code', '', DimensionCodeExpectedLbl, ChangeItemNextLbl)
                    else
                        Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, ChangeItemLbl, Path + '.code', Check.Received(Token), DimensionCodeExpectedLbl, ChangeItemNextLbl);
                end;
                if not (Entry.Get('action', Token) and ReadString(Token, ActionText)) then begin
                    ItemIsValid := false;
                    ActionText := '';
                    if not Entry.Get('action', Token) then
                        Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, ChangeItemLbl, Path + '.action', '', ActionExpectedLbl, ChangeItemNextLbl)
                    else
                        Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, ChangeItemLbl, Path + '.action', Check.Received(Token), ActionExpectedLbl, ChangeItemNextLbl);
                end else begin
                    if not (LowerCase(ActionText) in ['set', 'remove']) then begin
                        ItemIsValid := false;
                        Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, ChangeItemLbl, Path + '.action', CopyStr(ActionText, 1, 250), ActionExpectedLbl, ChangeItemNextLbl);
                    end;
                    ActionText := LowerCase(ActionText);
                end;
                if Entry.Get('value', Token) then
                    if not ReadString(Token, ValueText) then begin
                        ItemIsValid := false;
                        ValueText := '';
                        Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, StrSubstNo(FormatLbl, Path + '.value'), Path + '.value', Check.Received(Token), TextExpectedLbl, FormatNextLbl);
                    end;
                if (ActionText = 'set') and (ValueText = '') and ItemIsValid then begin
                    ItemIsValid := false;
                    Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, ChangeItemLbl, Path + '.value', '', ValueExpectedLbl, ChangeItemNextLbl);
                end;
                if ItemIsValid then begin
                    Normalized.Add('code', CodeText);
                    Normalized.Add('action', ActionText);
                    Normalized.Add('value', ValueText);
                    Changes.Add(Normalized);
                end;
            end;
        end;
    end;

    local procedure ReadMaxRows(Token: JsonToken): Boolean
    var
        Serialized: Text;
    begin
        if not Token.IsValue() then
            exit(false);
        Token.WriteTo(Serialized);
        if not Evaluate(MaxRows, Serialized) then
            exit(false);
        exit((MaxRows >= 1) and (MaxRows <= 100000));
    end;

    local procedure ReadString(Token: JsonToken; var Value: Text): Boolean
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

    /// <summary>Returns the target contract chapter.</summary>
    procedure GetTarget(var Target: JsonArray): Boolean
    begin
        exit(false);
    end;

    /// <summary>Returns the parameters contract chapter.</summary>
    procedure GetParameters(var Parameters: JsonArray): Boolean
    var
        Contracts: Codeunit "Msg Contract Mgt ori";
        Parameter: JsonObject;
    begin
        Parameters.Add(Contracts.Parameter('selection', 'array', true, 'Array of {target, entryNos} (keys of one registry table, each must exist; a document header cascades to its lines) and/or {documentNo, target} (header, lines and ledger entries of the document). Registry names: ' + Registry.ValidNames() + '.'));
        Parameters.Add(Contracts.Parameter('allowPartial', 'boolean', false, PartialParameterLbl));
        Parameters.Add(Contracts.Parameter('changes', 'array', true, 'Array of {code, action, value}. action "set" replaces or adds the value; "remove" deletes the dimension from the set.'));
        Parameters.Add(Contracts.Parameter('reason', 'string', false, 'Why the correction is made. Required when the setup has requireReason true (Dimensions.Setup.Get).'));
        Parameter := Contracts.Parameter('maxRows', 'integer', false, 'Largest number of rows the preview may return, 1 to 100000. Default 5000; above it the call is refused with nextStep "narrow the selection".');
        Parameter.Add('minimum', 1);
        Parameter.Add('maximum', 100000);
        Parameters.Add(Parameter);
        exit(true);
    end;

    /// <summary>Returns the response contract chapter.</summary>
    procedure GetResponse(var Response: JsonObject): Boolean
    var
        Contracts: Codeunit "Msg Contract Mgt ori";
        Fields: JsonArray;
        Children: JsonArray;
        TotalChildren: JsonArray;
        Field: JsonObject;
    begin
        Fields.Add(Contracts.ResponseField('status', 'string', 'Success.'));
        Fields.Add(Contracts.ResponseField('documentRefused', 'boolean', PartialNotesLbl));
        Fields.Add(Contracts.ResponseField('documents', 'array', PartialNotesLbl));
        Fields.Add(Contracts.ResponseField('allowPartial', 'boolean', PartialParameterLbl));
        Fields.Add(Contracts.ResponseField('rowCount', 'integer', 'Rows returned.'));
        Fields.Add(Contracts.ResponseField('okCount', 'integer', 'Rows with status ok.'));
        Fields.Add(Contracts.ResponseField('skippedCount', 'integer', 'Rows with status skipped.'));
        Fields.Add(Contracts.ResponseField('refusedCount', 'integer', 'Rows with status refused.'));
        TotalChildren.Add(Contracts.ResponseField('table', 'string', 'Registry name; document lines carry the name plus Line.'));
        TotalChildren.Add(Contracts.ResponseField('rows', 'integer', 'Rows of the table.'));
        TotalChildren.Add(Contracts.ResponseField('ok', 'integer', 'Rows ok.'));
        TotalChildren.Add(Contracts.ResponseField('skipped', 'integer', 'Rows skipped.'));
        TotalChildren.Add(Contracts.ResponseField('refused', 'integer', 'Rows refused.'));
        Field := Contracts.ResponseField('totals', 'array', 'Totals per table.');
        Field.Add('children', TotalChildren);
        Fields.Add(Field);
        Children.Add(Contracts.ResponseField('table', 'string', 'Registry name; document lines carry the name plus Line.'));
        Children.Add(Contracts.ResponseField('key', 'object', 'Primary key field names and values of the row.'));
        Children.Add(Contracts.ResponseField('dimensionSetId', 'integer', 'Current Dimension Set ID.'));
        Children.Add(Contracts.ResponseField('oldDimensions', 'array', 'Current {code, value} list.'));
        Children.Add(Contracts.ResponseField('newDimensions', 'array', 'New {code, value} list; absent when the row is skipped by the cascade rule or refused by the changes.'));
        Children.Add(Contracts.ResponseField('newDimensionSetId', 'integer', 'Dimension Set ID of the new list; the set may have been created.'));
        Children.Add(Contracts.ResponseField('status', 'string', 'ok, skipped or refused.'));
        Children.Add(Contracts.ResponseField('reason', 'string', 'Why a row is skipped ("own dimensions", "unchanged") or refused (first failure).'));
        Children.Add(Contracts.ResponseField('failures', 'array', 'Refused rows: objects {table, key, rule, message, nextStep}.'));
        Field := Contracts.ResponseField('rows', 'array', 'One row per header, line or ledger entry in the selection.');
        Field.Add('children', Children);
        Fields.Add(Field);
        Fields.Add(Contracts.ResponseField('previewToken', 'string', 'Hash of the selection, the changes and every row''s current Dimension Set ID.'));
        Fields.Add(Contracts.ResponseField('expiresAt', 'string', 'UTC time the preview expires, 30 minutes after the call.'));
        Response.Add('contentType', 'text/json');
        Response.Add('fields', Fields);
        Response.Add('whenEmpty', 'Success with rowCount 0 and an empty rows array.');
        exit(true);
    end;

    /// <summary>Returns the errors contract chapter.</summary>
    procedure GetErrors(var Errors: JsonArray): Boolean
    var
        Contracts: Codeunit "Msg Contract Mgt ori";
    begin
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::MissingParameter, 'selection or changes is missing, or reason is missing while the setup requires it.', 'Send the missing parameter; read requireReason with Dimensions.Setup.Get.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::InvalidParameter, 'Unknown target, a selection item or change without the needed fields, an unknown action, maxRows outside 1-100000, or more rows than maxRows (nextStep "narrow the selection").', 'Follow the parameters chapter; nothing was corrected.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, 'A parameter has the wrong type, or a key in entryNos of a ledger target is not a whole number.', FormatNextLbl));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::RecordNotFound, 'A key in entryNos has no row in the target, or is a production order that is not finished. parameter names the key, for example selection[1].entryNos[2]. The whole request is refused, without previewToken, also with allowPartial.', 'Find valid keys with Dimensions.Entries.Find.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::UnknownParameter, 'With strict true, the request data has a key that this type does not declare. Without strict the same key only gives a warning with this code in warnings[], and the answer is otherwise unchanged. Only keys at the top level of data are checked.', 'Remove the key or use the declared name; see the parameters chapter.'));
        Errors.Add(Contracts.ErrorEntry(Enum::"Bifrost Error Code ori"::MultipleErrors, 'Two or more request values are wrong. Every problem is listed in errors[] with its parameter path (for example changes[1].action), the value received and what was expected.', 'Fix every listed parameter and send the request again.'));
        exit(true);
    end;

    /// <summary>Returns the effect contract chapter.</summary>
    procedure GetEffect(var Effect: JsonObject): Boolean
    begin
        Effect.Add('effect', 'read');
        Effect.Add('changes', 'No posted entry or document is changed; Dimension Set records may be created.');
        Effect.Add('idempotent', true);
        Effect.Add('permissionSet', 'BIFROST DIMRead ori');
        exit(true);
    end;

    /// <summary>Returns the metering contract chapter.</summary>
    procedure GetMetering(var Metering: JsonObject): Boolean
    begin
        exit(false);
    end;

    /// <summary>Returns the related contract chapter.</summary>
    procedure GetRelated(var Related: JsonArray): Boolean
    begin
        exit(false);
    end;

    /// <summary>Returns the workflow contract chapter.</summary>
    procedure GetWorkflow(var Workflow: JsonObject): Boolean
    begin
        exit(false);
    end;

    /// <summary>Returns the examples contract chapter.</summary>
    procedure GetExamples(var Examples: JsonArray): Boolean
    var
        Contracts: Codeunit "Msg Contract Mgt ori";
    begin
        Examples.Add(Contracts.Example('Change a department on one G/L transaction', '{"type":"Dimensions.Correction.Preview","data":{"selection":[{"target":"G/L Entry","entryNos":[1042]}],"changes":[{"code":"DEPARTMENT","action":"set","value":"SALES"}],"reason":"Posted to the wrong department"}}', '{"status":"Success","rowCount":1,"okCount":1,"skippedCount":0,"refusedCount":0,"totals":[{"table":"G/L Entry","rows":1,"ok":1,"skipped":0,"refused":0}],"rows":[{"table":"G/L Entry","key":{"Entry No.":1042},"dimensionSetId":5,"oldDimensions":[{"code":"DEPARTMENT","value":"ADM"}],"newDimensions":[{"code":"DEPARTMENT","value":"SALES"}],"newDimensionSetId":6,"status":"ok"}],"previewToken":"3F2A...","expiresAt":"2026-01-31T10:30:00Z"}'));
        Examples.Add(Contracts.Example('Remove a project dimension from a posted sales invoice and its lines', '{"type":"Dimensions.Correction.Preview","data":{"selection":[{"documentNo":"103001","target":"Sales Invoice"}],"changes":[{"code":"PROJECT","action":"remove"}],"reason":"Wrong project"}}', '{"status":"Success","rowCount":2,"okCount":1,"skippedCount":1,"refusedCount":0,"totals":[{"table":"Sales Invoice","rows":1,"ok":1,"skipped":0,"refused":0},{"table":"Sales Invoice Line","rows":1,"ok":0,"skipped":1,"refused":0}],"rows":[{"table":"Sales Invoice","key":{"No.":"103001"},"status":"ok"},{"table":"Sales Invoice Line","key":{"Document No.":"103001","Line No.":10000},"status":"skipped"}],"previewToken":"9C1B...","expiresAt":"2026-01-31T10:30:00Z"}'));
        exit(true);
    end;

    /// <summary>Returns the overview contract chapter.</summary>
    procedure GetOverview(var Overview: Text): Boolean
    begin
        Overview := DescriptionLbl + ' ' + PartialNotesLbl;
        exit(true);
    end;

    /// <summary>Returns the notes contract chapter.</summary>
    procedure GetNotes(var Notes: Text): Boolean
    begin
        Notes := NotesLbl + ' ' + PartialNotesLbl + ' ' + PostingPeriodNotesLbl;
        exit(true);
    end;
}
