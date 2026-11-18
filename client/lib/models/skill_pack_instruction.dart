// Model lives in teampilot-agent-api (Spec 11 §89.33).
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        CopyInstruction,
        EnvInstruction,
        FromInstruction,
        PathInstruction,
        RunInstruction,
        ScriptInstruction,
        ShellInstruction,
        SkillPackInstruction,
        SkillsInstruction,
        WorkdirInstruction,
        parseSkillPackInstall,
        resolveUnderRoot,
        skillScriptIdFromPackageUrl;
