namespace Origo.Bifrost.Dimensions.Test;

using Origo.Bifrost.Dimensions;

/// <summary>Fails a correction run on the chosen row through the writer's test event, to prove the rollback.</summary>
codeunit 98351 "Dim Corr Fail Sub ori"
{
    EventSubscriberInstance = Manual;

    var
        FailRow: Integer;
        Seen: Integer;
        InjectedErr: Label 'Injected test failure.', Locked = true;

    /// <summary>Sets the 1-based row number on which the run fails.</summary>
    /// <param name="RowNumber">The row to fail.</param>
    procedure FailOnRow(RowNumber: Integer)
    begin
        FailRow := RowNumber;
        Seen := 0;
    end;

    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Dim Corr. Writer ori", OnBeforeWriteRow, '', false, false)]
    local procedure OnBeforeWriteRow(TableName: Text; KeyText: Text; var ErrorText: Text)
    begin
        Seen += 1;
        if Seen = FailRow then
            ErrorText := InjectedErr;
    end;
}
