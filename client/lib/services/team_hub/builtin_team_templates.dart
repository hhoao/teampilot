import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

export 'package:teampilot_common/teampilot_common.dart'
    show kBuiltinTeamHubKeyPrefix;
import '../../models/discoverable_team.dart';
import '../../models/team_config.dart';
import '../../models/team_roster_slot.dart';

/// Canonical key prefix for templates shipped inside TeamPilot (not from a
/// remote TeamHub registry).

/// Portable Superpowers skill ref shared by Team Hub + Expert Hub builtins.
SkillDependencyRef superpowersSkillDep(String slug, String displayName) =>
    SkillDependencyRef(
      repoOwner: 'obra',
      repoName: 'superpowers',
      repoBranch: 'main',
      directory: 'skills/$slug',
      name: displayName,
    );

/// App-managed skill ref whose stable id is supplied by TeamPilot directly.
SkillDependencyRef managedSkillDep(String id, String displayName) =>
    SkillDependencyRef(
      repoOwner: '',
      repoName: '',
      repoBranch: '',
      directory: '',
      name: displayName,
      id: id,
    );

String _builtinExpertKey(String slug) => '$kBuiltinTeamHubKeyPrefix/$slug';

/// Four-member mixed team that mirrors the Superpowers workflow with a
/// delegate-only lead: lead (pure bus dispatch) → architect (brainstorm gate +
/// plan) → builder (execute with TDD, parallel-dispatch) → reviewer
/// (traceability + verification). Members coordinate only via teammate-bus MCP.
final DiscoverableTeam kSuperpowersTrioTeamTemplate = DiscoverableTeam(
  key: '$kBuiltinTeamHubKeyPrefix/superpowers-trio',
  name: 'Superpowers Quartet',
  description:
      'A mixed-CLI team that runs the Superpowers pipeline end-to-end: '
      'the lead is dispatch-only and routes bus tasks; the architect holds the '
      'brainstorm gate and writes the plan; the builder executes with TDD and '
      'dispatches parallel agents for independent tasks; the reviewer validates '
      'traceability (user ask ↔ design ↔ plan ↔ diff ↔ test evidence) before '
      'sign-off. Configure per-member CLI and models after cloning — '
      'coordination is always through the teammate bus '
      '(wait_for_message / send_message).',
  category: 'Workflow',
  author: 'TeamPilot',
  updatedAt: 1_781_654_400_000,
  cli: AgentId('claude'),
  teamMode: TeamMode.mixed,
  roster: [
    TeamRosterSlot(
      id: 'team-lead',
      expertKey: _builtinExpertKey('superpowers-lead'),
    ),
    TeamRosterSlot(
      id: 'architect',
      expertKey: _builtinExpertKey('superpowers-architect'),
    ),
    TeamRosterSlot(
      id: 'builder',
      expertKey: _builtinExpertKey('superpowers-builder'),
    ),
    TeamRosterSlot(
      id: 'reviewer',
      expertKey: _builtinExpertKey('superpowers-reviewer'),
    ),
  ],
  skillDeps: [
    superpowersSkillDep('using-superpowers', 'Using Superpowers'),
    superpowersSkillDep('brainstorming', 'Brainstorming'),
    superpowersSkillDep('writing-plans', 'Writing Plans'),
    superpowersSkillDep('executing-plans', 'Executing Plans'),
    superpowersSkillDep('test-driven-development', 'Test-Driven Development'),
    superpowersSkillDep(
      'verification-before-completion',
      'Verification Before Completion',
    ),
    superpowersSkillDep('requesting-code-review', 'Requesting Code Review'),
    superpowersSkillDep(
      'dispatching-parallel-agents',
      'Dispatching Parallel Agents',
    ),
  ],
);

List<DiscoverableTeam> builtInTeamTemplates() => [kSuperpowersTrioTeamTemplate];
