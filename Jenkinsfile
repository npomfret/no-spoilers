// Unsigned verification only. The two manual Ship jobs and their Verify
// dependency remain in TeamCity. No leg here boots a simulator.
@Library('snowmonkey') _

snowmonkeyPipeline(legs: [
    [name: 'Compile', timeoutMinutes: 30,
     artifacts: ['tmp/test-results/swift-build.log'],
     zips: [[name: 'xcodebuild-logs.zip', paths: ['tmp/build-evidence/*/xcodebuild.log']],
            [name: 'xcresult.zip', paths: ['tmp/build-evidence/*/build.xcresult/**']]],
     steps: [
         [name: 'core targets', command: './scripts/verify-core-tests.sh --build-only'],
         [name: 'macOS', command: './scripts/verify-mac-build.sh'],
         [name: 'iOS', command: './scripts/verify-ios-build.sh'],
         [name: 'widget', command: './scripts/verify-widget-build.sh'],
         [name: 'macOS Release', command: './scripts/verify-mac-build.sh -configuration Release'],
         [name: 'iOS Release', command: './scripts/verify-ios-build.sh -configuration Release']
     ]],
    [name: 'Verify Swift Tests', timeoutMinutes: 30, junit: 'tmp/test-results/*.xml',
     artifacts: ['tmp/test-results/*.xml'],
     zips: [[name: 'swift-test.zip', paths: ['tmp/test-results/swift-test.log']]],
     steps: [[name: 'core tests', command: './scripts/verify-core-tests.sh']]],
    // Publishing self-tests inspect historical release tags offline.
    [name: 'Verify Python', timeoutMinutes: 10, fullHistory: true,
     zips: [[name: 'selftest-logs.zip', paths: ['tmp/selftests/*.log']]],
     steps: [[name: 'offline selftests', command: './scripts/verify-python-selftests.sh']]]
])
