// Shared engine lives in package:teampilot_common/ai_history (Spec 1/1B-6, §5.1).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_common/teampilot_common.dart'
    show
        countSplitLines,
        firstNonEmptyString,
        firstPositiveInt,
        kAiEditHunkMaxEncodedLines,
        optionalString,
        parsePositiveInt,
        splitLines,
        takeSplitLines,
        toolCallArgsMap;
