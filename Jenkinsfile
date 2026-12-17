@Library('snowmonkey') _

def legs = [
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
]

// Retain the two pilot job URLs and their history. The shared library
// requires a verified main SHA and a separate confirmation for an upload.
def platforms = ['ios-readiness': 'ios', 'macos-readiness': 'macos']
if (platforms.containsKey(env.JOB_BASE_NAME)) {
    def options = ['check': ' --check', 'archive-only': ' --archive-only', 'deliver': '']
    if (!options.containsKey(params.SHIP_MODE)) { error('Choose a Ship mode') }
    def evidence = 'tmp/ci/no-spoilers-ship/*/'
    snowmonkeyPipeline(legs: legs, deploy: [
        after: 'manual', timeoutMinutes: params.SHIP_MODE == 'check' ? 10 : 210,
        locks: ['high_cpu'],
        steps: [
            [name: 'CI author', command: "git config user.name 'Snowmonkey CI' && git config user.email 'ci@snowmonkey.co.uk'"],
            [name: 'ship', command: 'scripts/ci-publish.sh --platform ' + platforms[env.JOB_BASE_NAME] +
                ' --tested' + options[params.SHIP_MODE]]
        ],
        artifacts: [evidence + 'record.json', evidence + 'xcodebuild-*.log', evidence + '*.xcdistributionlogs/**'],
        zips: [[name: 'archive.xcresult.zip', paths: [evidence + 'archive.xcresult/**']]]
    ])
    return
}

snowmonkeyPipeline(legs: legs)
