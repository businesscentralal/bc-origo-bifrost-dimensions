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
