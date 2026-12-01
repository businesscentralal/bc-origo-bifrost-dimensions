namespace Origo.Bifrost.Dimensions;

/// <summary>
/// The correction log: one record per dimension correction run through Dimensions.Correction.Run. It holds who ran it, when,
/// why and from which message, never a customer's data. There is no page; the log is audited through the message types.
/// </summary>
table 10076510 "Dimension Correction ori"
{
    Caption = 'Dimension Correction', Comment = 'is-IS=Víddaleiðrétting';
    DataClassification = CustomerContent;
    Access = Internal;
    Extensible = false;

    fields
    {
        field(1; "Entry No."; Integer)
        {
            Caption = 'Entry No.', Comment = 'is-IS=Færslunr.';
            AutoIncrement = true;
            DataClassification = SystemMetadata;
        }
        field(2; Status; Enum "Dim. Correction Status ori")
        {
            Caption = 'Status', Comment = 'is-IS=Staða';
            DataClassification = SystemMetadata;
        }
        field(3; "User ID"; Code[50])
        {
            Caption = 'User ID', Comment = 'is-IS=Notandakenni';
            DataClassification = EndUserIdentifiableInformation;
        }
        field(4; "Created At"; DateTime)
        {
            Caption = 'Created At', Comment = 'is-IS=Stofnað';
            DataClassification = SystemMetadata;
        }
        field(5; Reason; Text[250])
        {
            Caption = 'Reason', Comment = 'is-IS=Ástæða';
            DataClassification = CustomerContent;
        }
        field(6; Source; Text[250])
        {
            Caption = 'Source', Comment = 'is-IS=Uppruni';
            DataClassification = SystemMetadata;
        }
        field(7; "Row Count"; Integer)
        {
            Caption = 'Row Count', Comment = 'is-IS=Fjöldi lína';
            DataClassification = SystemMetadata;
        }
        field(8; Error; Text[2048])
        {
            Caption = 'Error', Comment = 'is-IS=Villa';
            DataClassification = SystemMetadata;
        }
        field(9; Request; Blob)
        {
            Caption = 'Request', Comment = 'is-IS=Beiðni';
            DataClassification = CustomerContent;
        }
    }

    keys
    {
        key(PK; "Entry No.")
        {
            Clustered = true;
        }
    }
}
