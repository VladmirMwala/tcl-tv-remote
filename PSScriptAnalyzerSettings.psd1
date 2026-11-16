@{
  Severity     = @('Error', 'Warning')
  ExcludeRules = @(
    # Interactive console tool: coloured output to the host is intended.
    'PSAvoidUsingWriteHost'
    # Script-level functions, not cmdlets: -WhatIf/-Confirm would be noise. Disruptive actions
    # (restart, full rollback) confirm through the UI or a typed YES instead.
    'PSUseShouldProcessForStateChangingFunctions'
    # Names such as Get-TvApps / Get-TvConnections read better plural.
    'PSUseSingularNouns'
    # WPF event handlers take (sender, args) whether they use them or not.
    'PSReviewUnusedParameter'
    # Script-scoped state shared between handlers and timers triggers false positives.
    'PSUseDeclaredVarsMoreThanAssignments'
    # Best-effort probes (config read, socket close) deliberately ignore failures.
    'PSAvoidUsingEmptyCatchBlock'
  )
}
