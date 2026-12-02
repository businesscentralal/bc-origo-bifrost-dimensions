namespace Origo.Bifrost.Dimensions;

/// <summary>The state of a dimension correction in the correction log.</summary>
enum 10076512 "Dim. Correction Status ori"
{
    Extensible = false;

    /// <summary>The correction finished and its lines are in the log.</summary>
    value(0; Completed)
    {
        Caption = 'Completed', Comment = 'is-IS=Lokið';
    }
    /// <summary>The correction is being written.</summary>
    value(1; Running)
    {
        Caption = 'Running', Comment = 'is-IS=Í keyrslu';
    }
    /// <summary>The background correction failed; completed batches and their log lines remain.</summary>
    value(2; Failed)
    {
        Caption = 'Failed', Comment = 'is-IS=Mistókst';
    }
    /// <summary>The correction was undone.</summary>
    value(3; Undone)
    {
        Caption = 'Undone', Comment = 'is-IS=Afturkallað';
    }
}
