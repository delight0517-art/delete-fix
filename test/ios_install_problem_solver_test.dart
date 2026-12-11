import 'package:app_delete_assistant/desktop/build_solution_memory.dart';
import 'package:app_delete_assistant/desktop/ios_install_problem_solver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('mirror pattern id is distinct from generic stall', () {
    expect(
      BuildSolutionMemory.patternMirrorInstallStall,
      isNot(BuildSolutionMemory.patternInstallStuck),
    );
  });

  test('promoteFlutterInstallEarly inserts flutter after parallel wait', () {
    expect(
      promoteFlutterInstallEarlyForTesting(
        flutterDeployReady: true,
        order: <String>[
          BuildSolutionMemory.solutionWaitParallel,
          BuildSolutionMemory.solutionShortPathInstall,
          BuildSolutionMemory.solutionFlutterInstall,
          BuildSolutionMemory.solutionIosDeploy,
        ],
      ),
      <String>[
        BuildSolutionMemory.solutionWaitParallel,
        BuildSolutionMemory.solutionFlutterInstall,
        BuildSolutionMemory.solutionShortPathInstall,
        BuildSolutionMemory.solutionIosDeploy,
      ],
    );
  });

  test('promoteFlutterInstallEarly noop when no Flutter root capability', () {
    const List<String> order = <String>[
      BuildSolutionMemory.solutionWaitParallel,
      BuildSolutionMemory.solutionShortPathInstall,
    ];
    expect(
      promoteFlutterInstallEarlyForTesting(
        flutterDeployReady: false,
        order: order,
      ),
      order,
    );
  });
}
