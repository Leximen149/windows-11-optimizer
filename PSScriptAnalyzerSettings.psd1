@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        'PSAvoidUsingWriteHost'                          # an interactive tool, colors are intended
        'PSUseShouldProcessForStateChangingFunctions'    # -Preview does this job
        'PSUseSingularNouns'
        'PSReviewUnusedParameter'                        # does not see use inside script blocks
    )
}
