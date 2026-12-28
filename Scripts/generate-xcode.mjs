import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { fileURLToPath } from "node:url";

// Deterministic Xcode project generation, without XcodeGen or third-party gems.
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const checkProject = process.argv.includes("--check");
const projectOnly = process.argv.includes("--project-only");
function projectFile(file, text) {
  if (checkProject) {
    if (!fs.existsSync(file) || fs.readFileSync(file, "utf8") !== text) {
      throw new Error(`Stale ${path.relative(root, file)}; run node Scripts/generate-xcode.mjs --project-only`);
    }
  } else {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, text);
  }
}
const releaseVersion = fs.readFileSync(path.join(root, "VERSION"), "utf8").trim();
const buildNumber = fs.readFileSync(path.join(root, "Config/Info.plist"), "utf8")
  .match(/<key>CFBundleVersion<\/key>\s*<string>(\d+)<\/string>/)?.[1];
const iosBuild = fs.readFileSync(path.join(root, "Mobile/IOS_BUILD"), "utf8").trim();
if (!/^\d+$/.test(iosBuild)) throw new Error("Invalid iOS build number");
if (!/^\d+\.\d+\.\d+$/.test(releaseVersion) || !buildNumber) throw new Error("Invalid release version or build number");
const id = (name) => crypto.createHash("sha256").update(name).digest("hex").slice(0, 24).toUpperCase();
const quote = JSON.stringify;
const objects = [];
const object = (name, content) => { objects.push(`${id(name)} = { ${content} };`); return id(name); };
const list = (values) => `(${values.join(", ")})`;
const sourceRoot = path.join(root, "Sources/RailwayAtlas");
function swiftFiles(directory) {
  return fs.readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
    const file = path.join(directory, entry.name);
    return entry.isDirectory() ? swiftFiles(file) : entry.name.endsWith(".swift") ? [file] : [];
  }).sort();
}
const files = swiftFiles(sourceRoot).map((file) => {
  const relative = path.relative(root, file);
  return object(relative, `isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ${quote(relative)}; sourceTree = SOURCE_ROOT;`);
});
const resources = object("resources", 'isa = PBXFileReference; lastKnownFileType = folder; path = Sources/RailwayAtlas/Resources; sourceTree = SOURCE_ROOT;');
const frontierDirectory = object("frontiers", 'isa = PBXFileReference; lastKnownFileType = folder; path = Web/satellite-labels/frontiers; sourceTree = SOURCE_ROOT;');
const stationDirectory = object("station-directory", 'isa = PBXFileReference; lastKnownFileType = folder; path = Web/station-directory; sourceTree = SOURCE_ROOT;');
const metroDirectory = object("metro-directory", 'isa = PBXFileReference; lastKnownFileType = folder; path = Web/data/metro; sourceTree = SOURCE_ROOT;');
const metroFiles = ["Web/data/metro-index.json","Web/metro-source.js"].map(p=>object(p,`isa = PBXFileReference; lastKnownFileType = file; path = ${quote(p)}; sourceTree = SOURCE_ROOT;`));
const stationLibrary = object("station-library", 'isa = PBXFileReference; lastKnownFileType = sourcecode.javascript; path = Web/library.js; sourceTree = SOURCE_ROOT;');
const stationLatin = object("station-latin", 'isa = PBXFileReference; lastKnownFileType = file; path = Web/data/station-transliterations.js; sourceTree = SOURCE_ROOT;');
const gamesScript = object("games-script", 'isa = PBXFileReference; lastKnownFileType = sourcecode.javascript; path = Web/rail-games.js; sourceTree = SOURCE_ROOT;');
const gamesPack = object("games-pack", 'isa = PBXFileReference; lastKnownFileType = folder; path = Web/games; sourceTree = SOURCE_ROOT;');
const datedCalendar = ["Web/dated-calendar.js","Web/data/dated-calendar.json","Web/data/timetable-editions.json",
  "Web/data/train-history/reference-calls.json","Web/data/train-history/train-history.sqlite",
  "Web/data/train-history/LICENSE-MetroMan.txt"].map(p => object(p,`isa = PBXFileReference; lastKnownFileType = file; path = ${quote(p)}; sourceTree = SOURCE_ROOT;`));
// On iOS an app is a flat bundle. A top-level "Resources" directory makes
// Apple's bundle reader look there for Info.plist and misidentify the binary.
const iosResources = fs.readdirSync(path.join(sourceRoot, "Resources"), {withFileTypes: true})
  .filter(entry => entry.isFile() && !entry.name.startsWith("."))
  .map(entry => `Sources/RailwayAtlas/Resources/${entry.name}`).sort()
  .concat("Config/PrivacyInfo.xcprivacy")
  .map(relative => object(relative, `isa = PBXFileReference; lastKnownFileType = file; path = ${quote(relative)}; sourceTree = SOURCE_ROOT;`));
iosResources.push(object("world-stations", 'isa = PBXFileReference; lastKnownFileType = folder; path = Sources/RailwayAtlas/Resources/world-stations; sourceTree = SOURCE_ROOT;'));
iosResources.push(object("games-page", 'isa = PBXFileReference; lastKnownFileType = folder; path = Sources/RailwayAtlas/Resources/RailGames; sourceTree = SOURCE_ROOT;'));
iosResources.push(object("travel-prints", 'isa = PBXFileReference; lastKnownFileType = folder; path = Sources/RailwayAtlas/Resources/TravelPrints; sourceTree = SOURCE_ROOT;'));
iosResources.push(object("assistant-reader", 'isa = PBXFileReference; lastKnownFileType = folder; path = Web/assistant-reader; sourceTree = SOURCE_ROOT;'));
const catalog = object("catalog", 'isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Design/Assets.xcassets; sourceTree = SOURCE_ROOT;');
object("package", 'isa = XCLocalSwiftPackageReference; relativePath = ".";');
const targets = [];
const products = [];
for (const platform of ["macOS", "iOS"]) {
  const prefix = `RailwayAtlas-${platform}`;
  const sourceBuilds = files.map((file, n) => object(`${prefix}-source-${n}`, `isa = PBXBuildFile; fileRef = ${file};`));
  const sharedAssets = [catalog, stationDirectory, stationLibrary, metroDirectory, ...metroFiles, gamesScript, gamesPack, stationLatin, ...datedCalendar, frontierDirectory];
  const resourceBuilds = [...(platform === "iOS" ? iosResources : [resources]), ...sharedAssets].map((file, n) => object(`${prefix}-resource-${n}`, `isa = PBXBuildFile; fileRef = ${file};`));
  const dependency = object(`${prefix}-core`, `isa = XCSwiftPackageProductDependency; package = ${id("package")}; productName = RailwayCore;`);
  const link = object(`${prefix}-link`, `isa = PBXBuildFile; productRef = ${dependency};`);
  const sourcesPhase = object(`${prefix}-sources`, `isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ${list(sourceBuilds)}; runOnlyForDeploymentPostprocessing = 0;`);
  const resourcesPhase = object(`${prefix}-resources`, `isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ${list(resourceBuilds)}; runOnlyForDeploymentPostprocessing = 0;`);
  const frameworksPhase = object(`${prefix}-frameworks`, `isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (${link}); runOnlyForDeploymentPostprocessing = 0;`);
  const product = object(`${prefix}-product`, `isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = ${quote(`${prefix}.app`)}; sourceTree = BUILT_PRODUCTS_DIR;`);
  products.push(product);
  const configs = [];
  for (const configuration of ["Debug", "Release"]) {
    const settings = {
      PRODUCT_NAME: prefix,
      PRODUCT_BUNDLE_IDENTIFIER: `app.railwayatlas.${platform === "macOS" ? "mac" : "ios"}`,
      SWIFT_VERSION: "6.0",
      SWIFT_STRICT_CONCURRENCY: "complete",
      GENERATE_INFOPLIST_FILE: "YES",
      INFOPLIST_FILE: "Config/XcodeInfo.plist",
      INFOPLIST_KEY_CFBundleDisplayName: "铁道漫游",
      MARKETING_VERSION: releaseVersion,
      CURRENT_PROJECT_VERSION: platform === "iOS" ? String(Math.max(Number(iosBuild), Number(buildNumber))) : buildNumber,
      ASSETCATALOG_COMPILER_APPICON_NAME: "AppIcon",
      CODE_SIGN_STYLE: "Automatic",
      MACOSX_DEPLOYMENT_TARGET: "14.0",
      IPHONEOS_DEPLOYMENT_TARGET: "17.0",
      SDKROOT: platform === "macOS" ? "macosx" : "iphoneos",
      SUPPORTED_PLATFORMS: platform === "macOS" ? "macosx" : "iphoneos iphonesimulator",
      SWIFT_OPTIMIZATION_LEVEL: configuration === "Debug" ? "-Onone" : "-O",
      ENABLE_USER_SCRIPT_SANDBOXING: "YES",
      INFOPLIST_KEY_LSApplicationCategoryType: "public.app-category.travel"
    };
    if (platform === "iOS") {
      settings.INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
      settings.INFOPLIST_KEY_CFBundleDisplayName = "铁道漫游";
      settings.TARGETED_DEVICE_FAMILY = "1,2";
      settings.INFOPLIST_KEY_UILaunchScreen_Generation = "YES";
      settings.INFOPLIST_KEY_UIApplicationSceneManifest_Generation = "YES";
      settings.SUPPORTS_MACCATALYST = "NO";
    } else {
      settings.ENABLE_APP_SANDBOX = "YES";
      settings.ENABLE_HARDENED_RUNTIME = "YES";
      settings.ENABLE_OUTGOING_NETWORK_CONNECTIONS = "YES";
      settings.ENABLE_USER_SELECTED_FILES = "readwrite";
    }
    configs.push(object(`${prefix}-${configuration}`, `isa = XCBuildConfiguration; name = ${configuration}; buildSettings = { ${Object.entries(settings).map(([key, value]) => `${key} = ${quote(value)};`).join(" ")} };`));
  }
  const configList = object(`${prefix}-configurations`, `isa = XCConfigurationList; buildConfigurations = ${list(configs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;`);
  const target = object(prefix, `isa = PBXNativeTarget; name = ${quote(prefix)}; productName = ${quote(prefix)}; productType = "com.apple.product-type.application"; productReference = ${product}; buildConfigurationList = ${configList}; buildPhases = (${sourcesPhase}, ${frameworksPhase}, ${resourcesPhase}); buildRules = (); dependencies = (); packageProductDependencies = (${dependency});`);
  targets.push(target);
}
const testName = "StationBoardUITests";
const testFile = object("board-ui-file", 'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Checks/iOSStationBoardUITests.swift; sourceTree = SOURCE_ROOT;');
const testBuild = object("board-ui-build", `isa = PBXBuildFile; fileRef = ${testFile};`);
const testSources = object("board-ui-sources", `isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (${testBuild}); runOnlyForDeploymentPostprocessing = 0;`);
const testProduct = object("board-ui-product", `isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = ${testName}.xctest; sourceTree = BUILT_PRODUCTS_DIR;`);
const testConfigs = ["Debug", "Release"].map(name => object(`board-ui-${name}`, `isa = XCBuildConfiguration; name = ${name}; buildSettings = { PRODUCT_NAME = ${testName}; PRODUCT_BUNDLE_IDENTIFIER = app.railwayatlas.stationboardtests; GENERATE_INFOPLIST_FILE = YES; TARGETED_DEVICE_FAMILY = "1,2"; SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 17.0; SWIFT_VERSION = 5.0; TEST_TARGET_NAME = "RailwayAtlas-iOS"; };`));
const testConfigList = object("board-ui-configurations", `isa = XCConfigurationList; buildConfigurations = ${list(testConfigs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;`);
const testProxy = object("board-ui-proxy", `isa = PBXContainerItemProxy; containerPortal = ${id("project")}; proxyType = 1; remoteGlobalIDString = ${id("RailwayAtlas-iOS")}; remoteInfo = "RailwayAtlas-iOS";`);
const testDependency = object("board-ui-dependency", `isa = PBXTargetDependency; target = ${id("RailwayAtlas-iOS")}; targetProxy = ${testProxy};`);
targets.push(object(testName, `isa = PBXNativeTarget; name = ${testName}; productName = ${testName}; productType = "com.apple.product-type.bundle.ui-testing"; productReference = ${testProduct}; buildConfigurationList = ${testConfigList}; buildPhases = (${testSources}); buildRules = (); dependencies = (${testDependency});`));
products.push(testProduct);
const productGroup = object("products", `isa = PBXGroup; name = Products; children = ${list(products)}; sourceTree = "<group>";`);
const mainGroup = object("main-group", `isa = PBXGroup; children = ${list([...files, testFile, resources, ...iosResources, catalog, frontierDirectory, stationDirectory, stationLibrary, metroDirectory,...metroFiles, gamesScript, gamesPack, stationLatin, ...datedCalendar, productGroup])}; sourceTree = "<group>";`);
const projectConfigs = ["Debug", "Release"].map((name) => object(`project-${name}`, `isa = XCBuildConfiguration; name = ${name}; buildSettings = { CLANG_ENABLE_MODULES = YES; };`));
const projectConfigList = object("project-configs", `isa = XCConfigurationList; buildConfigurations = ${list(projectConfigs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;`);
object("project", `isa = PBXProject; attributes = { LastUpgradeCheck = 1600; }; buildConfigurationList = ${projectConfigList}; compatibilityVersion = "Xcode 14.0"; developmentRegion = zh_CN; knownRegions = (en, zh_CN, Base); mainGroup = ${mainGroup}; productRefGroup = ${productGroup}; projectDirPath = ""; projectRoot = ""; targets = ${list(targets)}; packageReferences = (${id("package")});`);
const projectDirectory = path.join(root, "RailwayAtlas.xcodeproj");
projectFile(path.join(projectDirectory, "project.pbxproj"),
  `// !$*UTF8*$!\n{\narchiveVersion = 1;\nclasses = {};\nobjectVersion = 56;\nobjects = {\n${objects.join("\n")}\n};\nrootObject = ${id("project")};\n}\n`);
const schemes = path.join(projectDirectory, "xcshareddata/xcschemes");
for (const platform of ["macOS", "iOS"]) {
  const name = `RailwayAtlas-${platform}`;
  const reference = `<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="${id(name)}" BuildableName="${name}.app" BlueprintName="${name}" ReferencedContainer="container:RailwayAtlas.xcodeproj"/>`;
  const tests = platform === "iOS" ? `<TestAction buildConfiguration="Release" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB"><Testables><TestableReference skipped="NO"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="${id(testName)}" BuildableName="${testName}.xctest" BlueprintName="${testName}" ReferencedContainer="container:RailwayAtlas.xcodeproj"/></TestableReference></Testables></TestAction>` : "";
  projectFile(path.join(schemes, `${name}.xcscheme`),
    `<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">${reference}</BuildActionEntry></BuildActionEntries></BuildAction>
${tests}
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">${reference}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">${reference}</BuildableProductRunnable></ProfileAction>
<AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>\n`);
}
if (checkProject || projectOnly) {
  console.log(checkProject ? "Xcode project and shared schemes match their inputs." : "Regenerated Xcode project and schemes; icon assets unchanged.");
  process.exit(0);
}
const assets = path.join(root, "Design/Assets.xcassets");
fs.mkdirSync(assets, { recursive: true });
fs.writeFileSync(path.join(assets, "Contents.json"), JSON.stringify({ info: { author: "xcode", version: 1 } }, null, 2));
fs.cpSync(path.join(root, "Design/AppIcon.appiconset"), path.join(assets, "AppIcon.appiconset"), { recursive: true });
// Modern Xcode supports a single opaque 1024px iOS source; retain all macOS slots.
const original = JSON.parse(fs.readFileSync(path.join(root, "Design/AppIcon.appiconset/Contents.json"), "utf8"));
const manifest = { images: [
  ...original.images.filter((image) => image.idiom === "mac"),
  { filename: "Icon-1024.png", idiom: "universal", platform: "ios", size: "1024x1024" }
], info: { author: "xcode", version: 1 } };
fs.writeFileSync(path.join(assets, "AppIcon.appiconset/Contents.json"), JSON.stringify(manifest, null, 2));
console.log("Generated Xcode project with macOS and iOS app targets.");
