#!/usr/bin/env python3
"""Run real simulated finger-input checks against an isolated, synthetic editor."""
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile

source = Path(__file__).resolve().parent.parent
root = Path(tempfile.mkdtemp(prefix="HumanTrail-ink-"))
project = root / "InkInput.xcodeproj"
(project / "xcshareddata/xcschemes").mkdir(parents=True)
objects = []
serial = 0

def obj(body):
    global serial
    serial += 1
    ident = f"{serial:024X}"
    objects.append(f"{ident} = {{ {body} }};")
    return ident

def quote(value):
    return '"' + str(value).replace('\\', '\\\\').replace('"', '\\"') + '"'

def file(path, kind):
    return obj(f"isa = PBXFileReference; lastKnownFileType = {kind}; path = {quote(path)}; sourceTree = \"<absolute>\";")

def phase(kind, refs):
    builds = [obj(f"isa = PBXBuildFile; fileRef = {ref};") for ref in refs]
    return obj(f"isa = {kind}; buildActionMask = 2147483647; files = ({','.join(builds)}); runOnlyForDeploymentPostprocessing = 0;")

def configs(settings):
    config = obj(f"isa = XCBuildConfiguration; buildSettings = {{ {settings} }}; name = Debug;")
    return obj(f"isa = XCConfigurationList; buildConfigurations = ({config}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Debug;")

app_files = [file(path, "sourcecode.swift") for path in sorted(source.glob("*.swift"))]
app_files.append(file(source / "Tests/JournalInkInputFixture.swift", "sourcecode.swift"))
test_file = file(source / "Tests/JournalInkInputUITests.swift", "sourcecode.swift")
fonts = file(source / "Fonts", "folder")
app_product = obj('isa = PBXFileReference; explicitFileType = wrapper.application; path = InkInputFixture.app; sourceTree = BUILT_PRODUCTS_DIR;')
test_product = obj('isa = PBXFileReference; explicitFileType = wrapper.cfbundle; path = InkInputUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR;')
products = obj(f'isa = PBXGroup; children = ({app_product},{test_product}); name = Products; sourceTree = "<group>";')
group = obj(f'isa = PBXGroup; children = ({",".join(app_files + [test_file, fonts, products])}); sourceTree = "<group>";')
common = 'ONLY_ACTIVE_ARCH = YES; SWIFT_VERSION = 5.0; SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 17.0; TARGETED_DEVICE_FAMILY = "1,2"; CODE_SIGNING_ALLOWED = NO; SWIFT_OPTIMIZATION_LEVEL = "-Onone"; ENABLE_TESTABILITY = YES; SUPPORTED_PLATFORMS = "iphonesimulator";'
app_config = configs(common + ' PRODUCT_BUNDLE_IDENTIFIER = private.humantrail.ink-input-fixture; PRODUCT_NAME = InkInputFixture; INFOPLIST_FILE = ' + quote(root / 'Info.plist') + '; SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG EXPORT_CHECK";')
app_sources = phase('PBXSourcesBuildPhase', app_files)
app_resources = phase('PBXResourcesBuildPhase', [fonts])
app_frameworks = phase('PBXFrameworksBuildPhase', [])
app_target = obj(f'isa = PBXNativeTarget; buildConfigurationList = {app_config}; buildPhases = ({app_sources},{app_frameworks},{app_resources}); buildRules = (); dependencies = (); name = InkInputFixture; productName = InkInputFixture; productReference = {app_product}; productType = "com.apple.product-type.application";')
test_config = configs(common + ' PRODUCT_BUNDLE_IDENTIFIER = private.humantrail.ink-input-tests; PRODUCT_NAME = InkInputUITests; GENERATE_INFOPLIST_FILE = YES; TEST_TARGET_NAME = InkInputFixture; LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks @loader_path/Frameworks";')
test_sources = phase('PBXSourcesBuildPhase', [test_file])
test_frameworks = phase('PBXFrameworksBuildPhase', [])
dep = obj(f'isa = PBXTargetDependency; target = {app_target};')
test_target = obj(f'isa = PBXNativeTarget; buildConfigurationList = {test_config}; buildPhases = ({test_sources},{test_frameworks}); buildRules = (); dependencies = ({dep}); name = InkInputUITests; productName = InkInputUITests; productReference = {test_product}; productType = "com.apple.product-type.bundle.ui-testing";')
project_config = configs('CLANG_ENABLE_MODULES = YES;')
project_id = obj(f'isa = PBXProject; attributes = {{ TargetAttributes = {{ {test_target} = {{ TestTargetID = {app_target}; }}; }}; }}; buildConfigurationList = {project_config}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en,Base); mainGroup = {group}; productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = ({app_target},{test_target});')
(project / 'project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n' + '\n'.join(objects) + '\n}; rootObject = ' + project_id + '; }\n')
(root / 'Info.plist').write_bytes(plistlib.dumps({
    'CFBundleExecutable': '$(EXECUTABLE_NAME)', 'CFBundleIdentifier': '$(PRODUCT_BUNDLE_IDENTIFIER)',
    'CFBundleName': 'Ink Input Fixture', 'CFBundlePackageType': 'APPL', 'CFBundleVersion': '1',
    'CFBundleShortVersionString': '1.0', 'LSRequiresIPhoneOS': True, 'UILaunchScreen': {},
    'UIApplicationSceneManifest': {'UIApplicationSupportsMultipleScenes': True, 'UISceneConfigurations': {}},
    'UIAppFonts': [f'Fonts/{path.name}' for path in (source / 'Fonts').glob('*.ttf')],
    'UISupportedInterfaceOrientations': ['UIInterfaceOrientationPortrait', 'UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight']
}))
def ref(target, name, product):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="{product}" BlueprintName="{name}" ReferencedContainer="container:InkInput.xcodeproj"/>'
app_ref = ref(app_target, 'InkInputFixture', 'InkInputFixture.app')
test_ref = ref(test_target, 'InkInputUITests', 'InkInputUITests.xctest')
(project / 'xcshareddata/xcschemes/InkInput.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.3"><BuildAction><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{app_ref}</BuildActionEntry><BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{test_ref}</BuildActionEntry></BuildActionEntries></BuildAction><TestAction buildConfiguration="Debug" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{test_ref}</TestableReference></Testables></TestAction><LaunchAction buildConfiguration="Debug"><BuildableProductRunnable>{app_ref}</BuildableProductRunnable></LaunchAction></Scheme>''')
env = dict(os.environ)
env.setdefault('DEVELOPER_DIR', '/Applications/Xcode.app/Contents/Developer')
destination = sys.argv[1] if len(sys.argv) > 1 else 'platform=iOS Simulator,name=iPhone 17e'
print(f'Synthetic ink input results: {root}', flush=True)
with (root / 'test.log').open('w') as log:
    result = subprocess.run(['xcodebuild', '-project', str(project), '-scheme', 'InkInput', '-configuration', 'Debug', '-destination', destination, '-derivedDataPath', str(root / 'Build'), '-resultBundlePath', str(root / 'Results.xcresult'), '-parallel-testing-enabled', 'NO', 'test'] + sys.argv[2:], env=env, stdout=log, stderr=subprocess.STDOUT)
print('\n'.join(line for line in (root / 'test.log').read_text().splitlines() if any(term in line for term in ['error:', 'Test Case', 'Executed ', '** TEST'])), flush=True)
sys.exit(result.returncode)
