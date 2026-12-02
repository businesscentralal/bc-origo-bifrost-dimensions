namespace Origo.Bifrost.Dimensions;

/// <summary>Task failure handler of a background correction: marks the correction Failed and records the task error.</summary>
codeunit 10076522 "Dim Corr Task Failed ori"
{
    Access = Internal;
    TableNo = "Dimension Correction ori";
    Permissions = tabledata "Dimension Correction ori" = rm;

    trigger OnRun()
    var
        Correction: Record "Dimension Correction ori";
        Background: Codeunit "Dim Corr Background ori";
    begin
        if not Correction.Get(Rec."Entry No.") then
            exit;
        if Correction.Status = Correction.Status::Running then
            Background.MarkFailed(Correction."Entry No.", GetLastErrorText());
    end;
}
