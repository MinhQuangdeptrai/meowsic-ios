'use strict';

const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '..', '..');
const IOS_DIR = path.join(ROOT, 'ios');
const APP_DIR = path.join(IOS_DIR, 'Meowsic');

const REQUIRED_FILES = [
  'ios/project.yml',
  'ios/Meowsic/Info.plist',
  'ios/Meowsic/Resources/firebase-config.example.json',
  'ios/Meowsic/Assets.xcassets/Contents.json',
  'ios/Meowsic/Assets.xcassets/AccentColor.colorset/Contents.json',
  'ios/Meowsic/Assets.xcassets/AppIcon.appiconset/Contents.json',
  'ios/Meowsic/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png',
  'ios/Meowsic/Assets.xcassets/DonateQR.imageset/Contents.json',
  'ios/Meowsic/Assets.xcassets/DonateQR.imageset/donate-qr.png',
  'ios/Meowsic/Core/Models.swift',
  'ios/Meowsic/Core/SyncConflictResolver.swift',
  'ios/Meowsic/Core/LocalStorageStore.swift',
  'ios/Meowsic/Services/AudioStreamSelector.swift',
  'ios/Meowsic/Services/YouTubeService.swift',
  'ios/Meowsic/Services/SoundCloudService.swift',
  'ios/Meowsic/Services/TikTokService.swift',
  'ios/Meowsic/Services/MeowsicShareCodec.swift',
  'ios/Meowsic/Services/LrclibService.swift',
  'ios/Meowsic/Services/WebLyricsService.swift',
  'ios/Meowsic/Services/RecommendationService.swift',
  'ios/Meowsic/Services/PremiumService.swift',
  'ios/Meowsic/Services/MediaCacheManager.swift',
  'ios/Meowsic/Services/ObsOverlayServer.swift',
  'ios/Meowsic/Services/LocalFilesService.swift',
  'ios/Meowsic/Services/OfflineDownloadManager.swift',
  'ios/Meowsic/Services/CompositeSourceService.swift',
  'ios/Meowsic/Services/PlayerController.swift',
  'ios/Meowsic/Services/FirebaseSyncService.swift',
  'ios/Meowsic/App/AppContainer.swift',
  'ios/Meowsic/App/MeowsicApp.swift',
  'ios/Meowsic/UI/Theme.swift',
  'ios/Meowsic/UI/CinemaVideoView.swift',
  'ios/Meowsic/UI/InfoModals.swift',
  'ios/Meowsic/UI/RootTabView.swift',
  'ios/Meowsic/UI/HomeView.swift',
  'ios/Meowsic/UI/SearchView.swift',
  'ios/Meowsic/UI/LibraryView.swift',
  'ios/Meowsic/UI/NowPlayingView.swift',
  'ios/Meowsic/UI/AccountSettingsView.swift',
  '.github/workflows/build-ios-ipa.yml',
  'docs/IOS_INSTALL_VI.md'
];

function fail(msg) {
  console.error('FAIL:', msg);
  process.exit(1);
}

// 1. Existence & non-empty checks
for (const rel of REQUIRED_FILES) {
  const full = path.join(ROOT, rel);
  if (!fs.existsSync(full)) fail(`Missing required file: ${rel}`);
  if (fs.statSync(full).size === 0) fail(`Empty file: ${rel}`);
}

// 2. Ensure NO .entitlements file (free Apple ID sideload safe)
function walk(dir) {
  let out = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) out = out.concat(walk(full));
    else out.push(full);
  }
  return out;
}

const allIosFiles = walk(IOS_DIR);
for (const f of allIosFiles) {
  if (f.endsWith('.entitlements')) {
    fail(`Unexpected .entitlements file found (breaks free sideload): ${f}`);
  }
}

// 3. Verify AppIcon-1024.png and donate-qr.png headers
const pngSig = '89504e470d0a1a0a';
const iconBuf = fs.readFileSync(path.join(APP_DIR, 'Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png'));
if (iconBuf.subarray(0, 8).toString('hex') !== pngSig) {
  fail('AppIcon-1024.png is not a valid PNG');
}
const width = iconBuf.readUInt32BE(16);
const height = iconBuf.readUInt32BE(20);
const colorType = iconBuf.readUInt8(25);
if (width !== 1024 || height !== 1024) {
  fail(`AppIcon-1024.png dimensions must be 1024x1024, got ${width}x${height}`);
}
if (colorType !== 2) {
  fail(`AppIcon-1024.png must be opaque RGB (colorType=2, no alpha), got colorType=${colorType}`);
}

const qrBuf = fs.readFileSync(path.join(APP_DIR, 'Assets.xcassets/DonateQR.imageset/donate-qr.png'));
if (qrBuf.subarray(0, 8).toString('hex') !== pngSig) {
  fail('donate-qr.png is not a valid PNG');
}

// 4. Verify project.yml excludes Info.plist from sources, uses Swift 5.0 & v1.2.0
const projYml = fs.readFileSync(path.join(IOS_DIR, 'project.yml'), 'utf8');
if (!projYml.includes('SWIFT_VERSION: "5.0"')) fail('project.yml must set SWIFT_VERSION: "5.0"');
if (!projYml.includes('MARKETING_VERSION: "1.2.0"')) fail('project.yml must set MARKETING_VERSION: "1.2.0"');
if (!projYml.includes('- Info.plist')) fail('project.yml must exclude Info.plist under sources');
if (!projYml.includes('GENERATE_INFOPLIST_FILE: "NO"')) fail('project.yml must set GENERATE_INFOPLIST_FILE: "NO"');

// 5. Verify Swift files brace/paren balance and iOS 16.0 API discipline
const swiftFiles = allIosFiles.filter((f) => f.endsWith('.swift'));
if (swiftFiles.length < 27) fail(`Expected >= 27 Swift files, got ${swiftFiles.length}`);

function checkSwiftSyntaxSanity(filePath) {
  const src = fs.readFileSync(filePath, 'utf8');
  let inLineComment = false;
  let inBlockComment = false;
  let inString = false;
  let escape = false;
  const stack = [];
  for (let i = 0; i < src.length; i += 1) {
    const ch = src[i];
    const next = src[i + 1] || '';
    if (inLineComment) {
      if (ch === '\n') inLineComment = false;
      continue;
    }
    if (inBlockComment) {
      if (ch === '*' && next === '/') { inBlockComment = false; i += 1; }
      continue;
    }
    if (inString) {
      if (escape) { escape = false; continue; }
      if (ch === '\\') { escape = true; continue; }
      if (ch === '"') inString = false;
      continue;
    }
    if (ch === '/' && next === '/') { inLineComment = true; i += 1; continue; }
    if (ch === '/' && next === '*') { inBlockComment = true; i += 1; continue; }
    if (ch === '"') { inString = true; continue; }
    if (ch === '{' || ch === '(' || ch === '[') stack.push(ch);
    else if (ch === '}' || ch === ')' || ch === ']') {
      const top = stack.pop();
      const expected = ch === '}' ? '{' : ch === ')' ? '(' : '[';
      if (top !== expected) {
        fail(`Delimiter mismatch in ${path.relative(ROOT, filePath)} near index ${i}: expected closing for ${top}, got ${ch}`);
      }
    }
  }
  if (stack.length > 0) {
    fail(`Unclosed delimiters in ${path.relative(ROOT, filePath)}: ${stack.join('')}`);
  }
}

for (const sf of swiftFiles) {
  checkSwiftSyntaxSanity(sf);
  const content = fs.readFileSync(sf, 'utf8');
  if (content.includes('ContentUnavailableView')) {
    fail(`${path.relative(ROOT, sf)} uses iOS 17+ ContentUnavailableView (deployment target is iOS 16.0)`);
  }
  if (/\.onChange\(of:[^)]+\)\s*\{\s*\w+\s*,\s*\w+\s+in/.test(content)) {
    fail(`${path.relative(ROOT, sf)} uses iOS 17+ 2-argument .onChange closure`);
  }
}

// 6. Verify iOS Audio, Sync Contract, and v1.2.0 Port Invariants
const selectorSrc = fs.readFileSync(path.join(APP_DIR, 'Services/AudioStreamSelector.swift'), 'utf8');
if (!selectorSrc.includes('isPlayableOnIOS') || !selectorSrc.includes('webm') || !selectorSrc.includes('opus')) {
  fail('AudioStreamSelector.swift must filter out webm/opus streams incompatible with AVPlayer');
}

const playerSrc = fs.readFileSync(path.join(APP_DIR, 'Services/PlayerController.swift'), 'utf8');
if (!playerSrc.includes('AVURLAssetHTTPHeaderFieldsKey') || !playerSrc.includes('MPNowPlayingInfoCenter')) {
  fail('PlayerController.swift missing AVURLAssetHTTPHeaderFieldsKey or MPNowPlayingInfoCenter');
}

const syncSrc = fs.readFileSync(path.join(APP_DIR, 'Services/FirebaseSyncService.swift'), 'utf8');
if (!syncSrc.includes('updateTransforms') || !syncSrc.includes('REQUEST_TIME')) {
  fail('FirebaseSyncService.swift must use Firestore updateTransforms REQUEST_TIME');
}

const resolverSrc = fs.readFileSync(path.join(APP_DIR, 'Core/SyncConflictResolver.swift'), 'utf8');
if (!resolverSrc.includes('case .tiktok, .local: return nil')) {
  fail('SyncConflictResolver.swift must exclude .tiktok and .local from Firestore sync');
}

const shareSrc = fs.readFileSync(path.join(APP_DIR, 'Services/MeowsicShareCodec.swift'), 'utf8');
if (!shareSrc.includes('MAX_WBITS + 16') || !shareSrc.includes('MAX_WBITS + 32')) {
  fail('MeowsicShareCodec.swift must use zlib GZIP windowBits (+16/+32) for Android/PC compatibility');
}

const recoSrc = fs.readFileSync(path.join(APP_DIR, 'Services/RecommendationService.swift'), 'utf8');
const genreCount = (recoSrc.match(/GenreDef\(/g) || []).length;
if (genreCount < 35) {
  fail(`RecommendationService.swift must define >= 35 genres (GenreDef), got ${genreCount}`);
}

const premSrc = fs.readFileSync(path.join(APP_DIR, 'Services/PremiumService.swift'), 'utf8');
if (!premSrc.includes('Curve25519')) {
  fail('PremiumService.swift must use CryptoKit Curve25519 Ed25519 verification');
}
const validBlockMatch = premSrc.match(/validCodeHashes:\s*Set<String>\s*=\s*\[([\s\S]*?)\]/);
const hashCount = validBlockMatch ? (validBlockMatch[1].match(/"[0-9a-f]{64}"/g) || []).length : 0;
if (hashCount !== 30) {
  fail(`PremiumService.swift must include 30 validCodeHashes entries, got ${hashCount}`);
}

const cacheSrc = fs.readFileSync(path.join(APP_DIR, 'Services/MediaCacheManager.swift'), 'utf8');
if (!cacheSrc.includes('400 * 1024 * 1024')) {
  fail('MediaCacheManager.swift must enforce 400 MB LRU cap (400 * 1024 * 1024)');
}

const obsSrc = fs.readFileSync(path.join(APP_DIR, 'Services/ObsOverlayServer.swift'), 'utf8');
if (!obsSrc.includes('48920')) {
  fail('ObsOverlayServer.swift must serve OBS overlay on port 48920');
}

// 7. Verify GitHub workflow & .gitignore secrets protection
const wf = fs.readFileSync(path.join(ROOT, '.github/workflows/build-ios-ipa.yml'), 'utf8');
if (!wf.includes('Meowsic-iOS.ipa') || !wf.includes('xcodegen generate')) {
  fail('build-ios-ipa.yml missing xcodegen or IPA packaging steps');
}

const gitignore = fs.readFileSync(path.join(ROOT, '.gitignore'), 'utf8');
if (!gitignore.includes('ios/Meowsic/Resources/firebase-config.json')) {
  fail('.gitignore must ignore ios/Meowsic/Resources/firebase-config.json');
}

console.log(`ALL IOS PROJECT CHECKS PASSED (${swiftFiles.length} Swift files, ${genreCount} genres, ${hashCount} PRE hashes verified)`);
