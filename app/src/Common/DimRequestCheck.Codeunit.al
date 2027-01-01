namespace Origo.Bifrost.Dimensions;

using Origo.Bifrost;

/// <summary>
/// Shared helpers of the Dimensions request readers: they collect every problem of a request in the
/// error collection of the Message Argument and answer once, with MultipleErrors when there are several.
/// </summary>
codeunit 10076526 "Dim Request Check ori"
{
    Access = Internal;

    var
        ProblemsLbl: Label 'The request has several problems. Each is listed in errors.', Comment = 'is-IS=Beiðnin hefur fleiri en eitt vandamál. Hvert þeirra er í errors.';
        UnknownTargetLbl: Label 'The target is not a supported table. Valid targets: %1.', Comment = '%1 = comma separated registry names; is-IS=Markmiðið er ekki studd tafla. Gild markmið: %1.';
        DidYouMeanLbl: Label 'The target is not a supported table. Did you mean "%1"? Valid targets: %2.', Comment = '%1 = closest registry name, %2 = comma separated registry names; is-IS=Markmiðið er ekki studd tafla. Áttirðu við "%1"? Gild markmið: %2.';
        TargetNextLbl: Label 'Send one of the valid target names exactly as listed.', Comment = 'is-IS=Sendu eitt af gildu heitunum nákvæmlega eins og þau eru skráð.';
        DidYouMeanNextLbl: Label 'Send the target as "%1", or one of the other valid names exactly as listed.', Comment = '%1 = closest registry name; is-IS=Sendu markmiðið sem "%1", eða eitt af hinum gildu heitunum nákvæmlega eins og þau eru skráð.';
        TargetExpectedLbl: Label 'a registry name from Dimensions.Entries.Find', Comment = 'is-IS=heiti úr skránni í Dimensions.Entries.Find';

        KeyFormatLbl: Label 'A key of %1 is an entry number, which is a whole number.', Comment = '%1 = registry name of the table; is-IS=Lykill í %1 er færslunúmer, sem er heiltala.';
        KeyFormatExpectedLbl: Label 'a whole number, as a number or as text', Comment = 'is-IS=heiltala, sem tala eða texti';
        KeyFormatNextLbl: Label 'Send the entry numbers of %1, for example 123 or "123". Find them with Dimensions.Entries.Find.', Comment = '%1 = registry name of the table; is-IS=Sendu færslunúmer úr %1, til dæmis 123 eða "123". Finndu þau með Dimensions.Entries.Find.';
        KeyUnknownLbl: Label 'The key %1 does not exist in %2.', Comment = '%1 = the key, %2 = registry name of the table; is-IS=Lykillinn %1 er ekki til í %2.';
        KeyUnknownNextLbl: Label 'Find valid keys with Dimensions.Entries.Find and send the request again. Nothing was corrected.', Comment = 'is-IS=Finndu gilda lykla með Dimensions.Entries.Find og sendu beiðnina aftur. Ekkert var leiðrétt.';
        NotFinishedLbl: Label 'The key %1 does not exist in %2 with status Finished.', Comment = '%1 = the key, %2 = registry name of the table; is-IS=Lykillinn %1 er ekki til í %2 með stöðuna Lokið.';
        NotFinishedNextLbl: Label 'Only finished production orders can be corrected. Finish the production order first, or find valid keys with Dimensions.Entries.Find. Nothing was corrected.', Comment = 'is-IS=Aðeins er hægt að leiðrétta framleiðslupantanir sem er lokið. Ljúktu framleiðslupöntuninni fyrst eða finndu gilda lykla með Dimensions.Entries.Find. Ekkert var leiðrétt.';

    /// <summary>Reads a key as a whole number in the Integer range, independent of the session language.</summary>
    /// <param name="KeyText">The key as text.</param>
    /// <param name="Number">Receives the number.</param>
    /// <returns>True when the text is a whole number.</returns>
    procedure ReadWholeNumber(KeyText: Text; var Number: Integer): Boolean
    begin
        KeyText := DelChr(KeyText, '<>', ' ');
        if (KeyText = '') or (DelChr(KeyText, '=', '-0123456789') <> '') then
            exit(false);
        exit(Evaluate(Number, KeyText, 9));
    end;

    /// <summary>Collects the error of a key that is not a whole number although the table is keyed by entry number.</summary>
    /// <param name="Argument">Request and response envelope.</param>
    /// <param name="Parameter">The indexed path of the key.</param>
    /// <param name="Token">The key as sent.</param>
    /// <param name="TargetName">The registry name of the table.</param>
    procedure AddKeyFormat(var Argument: Record "Message Argument ori"; Parameter: Text; Token: JsonToken; TargetName: Text)
    begin
        Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameterFormat, StrSubstNo(KeyFormatLbl, TargetName), Parameter, Received(Token), KeyFormatExpectedLbl, StrSubstNo(KeyFormatNextLbl, TargetName));
    end;

    /// <summary>Collects the error of a well-formed key without a row that can be selected.</summary>
    /// <param name="Argument">Request and response envelope.</param>
    /// <param name="Parameter">The indexed path of the key.</param>
    /// <param name="Token">The key as sent.</param>
    /// <param name="TargetName">The registry name of the table.</param>
    /// <param name="NotFinished">True when the key is a production order that is not finished.</param>
    procedure AddUnknownKey(var Argument: Record "Message Argument ori"; Parameter: Text; Token: JsonToken; TargetName: Text; NotFinished: Boolean)
    begin
        if NotFinished then
            Argument.AddError(Enum::"Bifrost Error Code ori"::RecordNotFound, StrSubstNo(NotFinishedLbl, Received(Token), TargetName), Parameter, Received(Token), '', NotFinishedNextLbl)
        else
            Argument.AddError(Enum::"Bifrost Error Code ori"::RecordNotFound, StrSubstNo(KeyUnknownLbl, Received(Token), TargetName), Parameter, Received(Token), '', KeyUnknownNextLbl);
    end;

    /// <summary>Returns a JSON value as sent, shortened for the received property of an error.</summary>
    procedure Received(Token: JsonToken): Text
    var
        Serialized: Text;
    begin
        Token.WriteTo(Serialized);
        if (StrLen(Serialized) >= 2) and (CopyStr(Serialized, 1, 1) = '"') and (CopyStr(Serialized, StrLen(Serialized), 1) = '"') then
            Serialized := CopyStr(Serialized, 2, StrLen(Serialized) - 2);
        exit(CopyStr(Serialized, 1, 250));
    end;

    /// <summary>Tells whether a key in entryNos is a plain value: not an object, a list or null.</summary>
    /// <returns>True for a value other than null.</returns>
    procedure IsKeyValue(Token: JsonToken): Boolean
    begin
        // AL evaluates every part of a boolean expression, so AsValue() must not be reached for an object or a list.
        if not Token.IsValue() then
            exit(false);
        exit(not Token.AsValue().IsNull());
    end;

    /// <summary>Answers the collected errors, when there are any.</summary>
    /// <returns>True when the request is clean; false when the answer was set.</returns>
    procedure Finish(var Argument: Record "Message Argument ori"): Boolean
    begin
        if not Argument.HasCollectedErrors() then
            exit(true);
        Argument.RespondWithCollectedErrors(Enum::"Bifrost Error Code ori"::MultipleErrors, ProblemsLbl);
        exit(false);
    end;

    /// <summary>Collects the unknown target error, with the closest registry name when there is one.</summary>
    procedure AddUnknownTarget(var Argument: Record "Message Argument ori"; Parameter: Text; ReceivedName: Text)
    var
        Registry: Codeunit "Dim Target Registry ori";
        Closest: Text;
    begin
        Closest := ClosestTarget(ReceivedName);
        if Closest = '' then
            Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, StrSubstNo(UnknownTargetLbl, Registry.ValidNames()), Parameter, CopyStr(ReceivedName, 1, 250), TargetExpectedLbl, TargetNextLbl)
        else
            Argument.AddError(Enum::"Bifrost Error Code ori"::InvalidParameter, StrSubstNo(DidYouMeanLbl, Closest, Registry.ValidNames()), Parameter, CopyStr(ReceivedName, 1, 250), TargetExpectedLbl, StrSubstNo(DidYouMeanNextLbl, Closest));
    end;

    /// <summary>Finds the registry name nearest to a name, ignoring case, spaces, punctuation and a plural s.</summary>
    /// <returns>The registry name, or empty when none is near enough.</returns>
    procedure ClosestTarget(Name: Text) Closest: Text
    var
        Registry: Codeunit "Dim Target Registry ori";
        Targets: List of [Integer];
        Ordinal: Integer;
        Candidate: Text;
        Wanted: Text;
        Distance: Integer;
        Best: Integer;
    begin
        Wanted := Normalize(Name);
        if Wanted = '' then
            exit('');
        Best := 3;
        Registry.ListAvailable(Targets);
        foreach Ordinal in Targets do begin
            Candidate := Format(Enum::"Dim. Correction Target ori".FromInteger(Ordinal));
            Distance := EditDistance(Wanted, Normalize(Candidate));
            if Distance < Best then begin
                Best := Distance;
                Closest := Candidate;
            end;
        end;
        if StrLen(Wanted) < 4 then
            if Best > 1 then
                exit('');
    end;

    local procedure Normalize(Value: Text) Result: Text
    begin
        Result := LowerCase(DelChr(Value, '=', ' .-_/'));
        if (StrLen(Result) > 3) and (CopyStr(Result, StrLen(Result), 1) = 's') then
            Result := CopyStr(Result, 1, StrLen(Result) - 1);
    end;

    local procedure EditDistance(A: Text; B: Text): Integer
    var
        Previous: List of [Integer];
        Current: List of [Integer];
        I: Integer;
        J: Integer;
        Cost: Integer;
        Best: Integer;
    begin
        for J := 0 to StrLen(B) do
            Previous.Add(J);
        for I := 1 to StrLen(A) do begin
            Clear(Current);
            Current.Add(I);
            for J := 1 to StrLen(B) do begin
                Cost := 1;
                if CopyStr(A, I, 1) = CopyStr(B, J, 1) then
                    Cost := 0;
                Best := Previous.Get(J) + Cost;
                if Previous.Get(J + 1) + 1 < Best then
                    Best := Previous.Get(J + 1) + 1;
                if Current.Get(J) + 1 < Best then
                    Best := Current.Get(J) + 1;
                Current.Add(Best);
            end;
            Previous := Current;
        end;
        exit(Previous.Get(StrLen(B) + 1));
    end;
}
