namespace Origo.Bifrost.Dimensions;

/// <summary>One corrected record of a dimension correction: its table, SystemId, key and the old and new Dimension Set ID.</summary>
table 10076511 "Dim. Correction Line ori"
{
    Caption = 'Dimension Correction Line', Comment = 'is-IS=Lína víddaleiðréttingar';
    DataClassification = CustomerContent;
    Access = Internal;
    Extensible = false;

    fields
    {
        field(1; "Correction No."; Integer)
        {
            Caption = 'Correction No.', Comment = 'is-IS=Leiðréttingarnr.';
            DataClassification = SystemMetadata;
            TableRelation = "Dimension Correction ori";
        }
        field(2; "Line No."; Integer)
        {
            Caption = 'Line No.', Comment = 'is-IS=Línunr.';
            DataClassification = SystemMetadata;
        }
        field(3; "Table No."; Integer)
        {
            Caption = 'Table No.', Comment = 'is-IS=Töflunr.';
            DataClassification = SystemMetadata;
        }
        field(4; "Record SystemId"; Guid)
        {
            Caption = 'Record SystemId', Comment = 'is-IS=SystemId færslu';
            DataClassification = SystemMetadata;
        }
        field(5; "Key Text"; Text[250])
        {
            Caption = 'Key Text', Comment = 'is-IS=Lykiltexti';
            DataClassification = CustomerContent;
        }
        field(6; "Old Dimension Set ID"; Integer)
        {
            Caption = 'Old Dimension Set ID', Comment = 'is-IS=Gamalt víddarsett';
            DataClassification = SystemMetadata;
        }
        field(7; "New Dimension Set ID"; Integer)
        {
            Caption = 'New Dimension Set ID', Comment = 'is-IS=Nýtt víddarsett';
            DataClassification = SystemMetadata;
        }
    }

    keys
    {
        key(PK; "Correction No.", "Line No.")
        {
            Clustered = true;
        }
    }
}
