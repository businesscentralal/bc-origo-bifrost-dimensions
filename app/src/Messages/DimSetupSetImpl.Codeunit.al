namespace Origo.Bifrost.Dimensions;

using Origo.Bifrost;

/// <summary>Changes the dimension correction setup and replaces the Bifrost blocked-dimension list.</summary>
codeunit 10076498 "Dim Setup Set Impl ori" implements "Msg Interface ori", "Msg Discovery ori", "Msg Contract ori"
{
    Access = Internal;

    var
        SetupMsgMgt: Codeunit "Dim Setup Msg Mgt ori";

    /// <summary>Reports availability for users who may read and write both the setup and the Bifrost blocked-dimension list.</summary>
    /// <returns>True when the user has the required permission on both tables.</returns>
    procedure IsEnabled(): Boolean
    var
        BlockedDim: Record "Dim. Corr. Blocked Dim. ori";
        Setup: Record "Dimension Corr. Setup ori";
    begin
        exit(Setup.ReadPermission() and Setup.WritePermission() and BlockedDim.ReadPermission() and BlockedDim.WritePermission());
    end;

    /// <summary>No Foundation record filter is used.</summary>
    /// <returns>Zero.</returns>
    procedure GetFilterTableNo(): Integer
    begin
        exit(0);
    end;

    /// <summary>Returns the localized description.</summary>
    /// <returns>The description.</returns>
    procedure GetDescription(): Text[250]
    begin
        exit(SetupMsgMgt.Description(Enum::"Message Type ori"::"Dimensions.Setup.Set"));
    end;

    /// <summary>Declares the message direction.</summary>
    /// <returns>The direction.</returns>
    procedure GetMessageDirection(): Enum "Msg Direction ori"
    begin
        exit(Enum::"Msg Direction ori"::Inbound);
    end;

    /// <summary>Returns the localized search keywords.</summary>
    /// <returns>The keywords.</returns>
    procedure GetKeywords(): Text
    var
        KeywordsLbl: Label 'change dimension correction setup, block dimensions, set background threshold, require reason for corrections', Comment = 'is-IS=breyta uppsetningu víddaleiðréttinga, læsa víddum, stilla mörk bakgrunnsvinnslu, krefjast ástæðu fyrir leiðréttingu, víddir';
    begin
        exit(KeywordsLbl);
    end;

    /// <summary>Returns the localized selection help.</summary>
    /// <returns>The selection description.</returns>
    procedure GetSelectionDescription(): Text
    begin
        exit(SetupMsgMgt.Description(Enum::"Message Type ori"::"Dimensions.Setup.Set"));
    end;

    /// <summary>Refuses a caller without the right to the setup, then runs the licensed request through the shared setup handler.</summary>
    /// <param name="Argument">Request and response envelope.</param>
    procedure ExecuteBifrostTask(var Argument: Record "Message Argument ori")
    begin
        if not IsEnabled() then begin
            SetupMsgMgt.RespondPermissionDenied(Enum::"Message Type ori"::"Dimensions.Setup.Set", Argument);
            exit;
        end;
        Argument.AssertIsLicensed();
        Argument.AssertVersion1();
        SetupMsgMgt.Execute(Enum::"Message Type ori"::"Dimensions.Setup.Set", Argument);
    end;

    /// <summary>Returns the envelope contract chapter.</summary>
    /// <param name="Envelope">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetEnvelope(var Envelope: JsonObject): Boolean
    begin
        Envelope := SetupMsgMgt.Envelope(Enum::"Message Type ori"::"Dimensions.Setup.Set");
        exit(true);
    end;

    /// <summary>No target chapter: the setup is per company.</summary>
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
    begin
        Parameters := SetupMsgMgt.Parameters(Enum::"Message Type ori"::"Dimensions.Setup.Set");
        exit(true);
    end;

    /// <summary>Returns the response contract chapter.</summary>
    /// <param name="Response">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetResponse(var Response: JsonObject): Boolean
    begin
        Response := SetupMsgMgt.Response();
        exit(true);
    end;

    /// <summary>Returns the errors contract chapter.</summary>
    /// <param name="Errors">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetErrors(var Errors: JsonArray): Boolean
    begin
        Errors := SetupMsgMgt.Errors(Enum::"Message Type ori"::"Dimensions.Setup.Set");
        exit(true);
    end;

    /// <summary>Returns the effect contract chapter.</summary>
    /// <param name="Effect">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetEffect(var Effect: JsonObject): Boolean
    begin
        Effect := SetupMsgMgt.Effect(Enum::"Message Type ori"::"Dimensions.Setup.Set");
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
        Related.Add(Contracts.RelatedEntry('Dimensions.Setup.Get', 'To read the current values and both blocked lists before a change.'));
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
    begin
        Examples := SetupMsgMgt.Examples(Enum::"Message Type ori"::"Dimensions.Setup.Set");
        exit(true);
    end;

    /// <summary>Returns the overview contract chapter.</summary>
    /// <param name="Overview">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetOverview(var Overview: Text): Boolean
    begin
        Overview := SetupMsgMgt.Description(Enum::"Message Type ori"::"Dimensions.Setup.Set");
        exit(true);
    end;

    /// <summary>Returns the notes contract chapter.</summary>
    /// <param name="Notes">Receives the chapter.</param>
    /// <returns>True.</returns>
    procedure GetNotes(var Notes: Text): Boolean
    begin
        Notes := SetupMsgMgt.Notes(Enum::"Message Type ori"::"Dimensions.Setup.Set");
        exit(true);
    end;
}
