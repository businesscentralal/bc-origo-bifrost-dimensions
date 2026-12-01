namespace Origo.Bifrost.Dimensions.Test;

using Origo.Bifrost.Dimensions;

/// <summary>Keeps Dimensions.Correction.Run from scheduling its background task, so a test can run the task codeunit itself.</summary>
codeunit 98371 "Dim Corr Skip Task Sub ori"
{
    EventSubscriberInstance = Manual;

    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Dim Corr Run Impl ori", OnBeforeScheduleTask, '', false, false)]
    local procedure OnBeforeScheduleTask(var Skip: Boolean)
    begin
        Skip := true;
    end;
}
