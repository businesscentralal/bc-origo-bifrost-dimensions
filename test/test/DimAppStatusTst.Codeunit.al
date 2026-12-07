namespace Origo.Bifrost.Dimensions.Test;

using Origo.Bifrost;
using System.Globalization;
using System.TestLibraries.Utilities;

/// <summary>
/// #30: Bifrost Dimensions answers the Foundation event of Help.Apps.Get (OnGetAppStatus), in LCID 1033 and 1039.
/// The app needs no setup, so it is always ready, has no steps, names Dimensions.Entries.Find as the next step and
/// carries one note. The answer of another app is not touched.
/// </summary>
codeunit 98303 "Dim App Status Tst ori"
{
    Subtype = Test;
    TestPermissions = Disabled;

    var
        Assert: Codeunit "Library Assert";
        OwnNameTok: Label 'Bifrost Dimensions', Locked = true;

    /// <summary>AC6 detail call: the app answered, is ready, has the next step and the note, LCID 1033.</summary>
    [Test]
    procedure Detail_1033()
    begin
        VerifyDetail(1033, 'Dimensions.Entries.Find to find posted entries', 'No setup is needed');
    end;

    /// <summary>AC6 detail call, LCID 1039.</summary>
    [Test]
    procedure Detail_1039()
    begin
        VerifyDetail(1039, 'Dimensions.Entries.Find til að finna', 'Engin uppsetning');
    end;

    /// <summary>AC6 overview call: the app is listed as ready, LCID 1033.</summary>
    [Test]
    procedure Overview_1033()
    begin
        VerifyOverview(1033);
    end;

    /// <summary>AC6 overview call, LCID 1039.</summary>
    [Test]
    procedure Overview_1039()
    begin
        VerifyOverview(1039);
    end;

    /// <summary>AC6 another app's id is ignored: Foundation keeps its own answer for itself.</summary>
    [Test]
    procedure OtherAppIsIgnored()
    var
        Detail: JsonObject;
        OriginalLanguage: Integer;
    begin
        OriginalLanguage := GlobalLanguage();
        GlobalLanguage(1033);
        Detail := Invoke('Bifrost Foundation');
        GlobalLanguage(OriginalLanguage);
        Assert.AreNotEqual('app', Detail.GetText('statusSource'), 'Dimensions must not answer for Foundation: ' + Format(Detail));
        Assert.IsFalse(Format(Detail).Contains('Dimensions.Entries.Find'), 'Foundation entry carries no Dimensions next step.');
    end;

    local procedure VerifyDetail(Lcid: Integer; ExpectedNext: Text; ExpectedNote: Text)
    var
        Detail: JsonObject;
        Token: JsonToken;
        OriginalLanguage: Integer;
    begin
        OriginalLanguage := GlobalLanguage();
        GlobalLanguage(Lcid);
        Detail := Invoke(OwnNameTok);
        GlobalLanguage(OriginalLanguage);
        Assert.AreEqual('app', Detail.GetText('statusSource'), 'The app answered: ' + Format(Detail));
        Assert.IsTrue(Detail.GetBoolean('ready'), 'No setup is required, so the app is ready.');
        Assert.IsTrue(Detail.GetText('nextStep').Contains(ExpectedNext), 'Next step names the read type: ' + Detail.GetText('nextStep'));
        Assert.AreEqual('Dimensions.Entries.Find', Detail.GetText('nextMessageType'), 'Next message type.');
        if Detail.Get('setupSteps', Token) then
            Assert.AreEqual(0, Token.AsArray().Count(), 'No setup steps.');
        Detail.Get('notes', Token);
        Assert.AreEqual(1, Token.AsArray().Count(), 'One note.');
        Token.AsArray().Get(0, Token);
        Assert.IsTrue(Token.AsValue().AsText().Contains(ExpectedNote), 'Note wording: ' + Token.AsValue().AsText());
        Assert.IsFalse(Format(Detail).Contains('Force'), 'Never suggests Force.');
    end;

    local procedure VerifyOverview(Lcid: Integer)
    var
        Overview: JsonObject;
        Ready: JsonToken;
        Entry: JsonToken;
        OriginalLanguage: Integer;
        Found: Boolean;
    begin
        OriginalLanguage := GlobalLanguage();
        GlobalLanguage(Lcid);
        Overview := Invoke('');
        GlobalLanguage(OriginalLanguage);
        Overview.Get('ready', Ready);
        foreach Entry in Ready.AsArray() do
            if Entry.AsObject().GetText('name') = OwnNameTok then begin
                Found := true;
                Assert.AreEqual('app', Entry.AsObject().GetText('statusSource'), 'Overview shows the app answered.');
            end;
        Assert.IsTrue(Found, 'Bifrost Dimensions is in the ready bucket: ' + Format(Overview));
    end;

    local procedure Invoke(Subject: Text[250]) Reply: JsonObject
    var
        Dispatcher: Codeunit "Dispatcher ori";
        Request: BigText;
        Response: BigText;
        ResponseType: Text[100];
        TextResponse: Text;
    begin
        Request.AddText('{}');
        Dispatcher.Execute(Enum::"Message Type ori"::"Help.Apps.Get", Enum::"Message Version ori"::"1.0", Subject, '', 'application/json', Request, Response, ResponseType, true);
        Response.GetSubText(TextResponse, 1);
        Assert.IsTrue(Reply.ReadFrom(TextResponse), 'Structured dispatch response: ' + TextResponse);
    end;
}
