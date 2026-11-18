/// Key prefix shared by the built-in team-hub expert templates.
///
/// Lives here rather than next to the templates because the default roster and
/// the expert-hub builders both derive keys from it, and the roster belongs to
/// the agent model layer.
const kBuiltinTeamHubKeyPrefix = 'teampilot/builtin';
