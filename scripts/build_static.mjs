import { createHash } from 'node:crypto';
import { cp, mkdir, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import * as esbuild from 'esbuild';
import sharp from 'sharp';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, '..');
const outputDir = path.join(repoRoot, 'dist');
const assetSourceDir = path.join(repoRoot, 'assets');
const assetOutputDir = path.join(outputDir, 'assets');

const staticEntries = ['404.html', 'changelog', 'home-court-advantage', 'ideas', 'index.html', 'compare', 'league-composition', 'nwar', 'player', 'players', 'query', 'round', 'round-preview', 'scoreflow', 'team-logos', 'international'];
const htmlEntries = ['404.html', 'changelog/index.html', 'home-court-advantage/index.html', 'ideas/index.html', 'index.html', 'compare/index.html', 'league-composition/index.html', 'nwar/index.html', 'player/index.html', 'players/index.html', 'query/index.html', 'round/index.html', 'round-preview/index.html', 'scoreflow/index.html', 'international/index.html', 'international/players/index.html', 'international/player/index.html', 'international/query/index.html', 'international/compare/index.html'];
const fingerprintedAssets = ['app.js', 'charts.js', 'compare.js', 'config.js', 'home-court-advantage.js', 'ideas.js', 'league-composition.js', 'nwar.js', 'player-shared.js', 'player.js', 'players.js', 'query.js', 'round.js', 'round-preview.js', 'scoreflow.js', 'styles.css', 'styles-query.css', 'styles-international.css', 'telemetry.js', 'theme.js', 'international.js', 'international-players.js', 'international-player.js', 'international-query.js', 'international-compare.js'];

const htmlExtraStylesheets = {
  'query/index.html': ['styles-query.css'],
  'international/query/index.html': ['styles-query.css'],
  'international/index.html': ['styles-international.css'],
  'international/players/index.html': ['styles-international.css'],
  'international/player/index.html': ['styles-international.css'],
  'international/compare/index.html': ['styles-international.css']
};

const hashContent = (content) => createHash('sha256').update(content).digest('hex').slice(0, 10);
const fingerprintName = (assetName, content) => {
  const parsed = path.parse(assetName);
  return `${parsed.name}.${hashContent(content)}${parsed.ext}`;
};

function splitMarkedCss(source) {
  const sections = new Map();
  let core = source;
  const markerPattern = /\/\* build:(query|international):(start|end) \*\//g;
  const markers = [...source.matchAll(markerPattern)];

  for (const name of ['query', 'international']) {
    const starts = markers.filter((marker) => marker[1] === name && marker[2] === 'start');
    const ends = markers.filter((marker) => marker[1] === name && marker[2] === 'end');
    if (!starts.length || starts.length !== ends.length) {
      throw new Error(`Missing or unbalanced ${name} CSS build markers.`);
    }

    const chunks = [];
    for (let index = 0; index < starts.length; index += 1) {
      const start = starts[index];
      const end = ends[index];
      if (start.index > end.index) {
        throw new Error(`Invalid ${name} CSS build marker order.`);
      }
      chunks.push(source.slice(start.index + start[0].length, end.index));
    }
    sections.set(name, chunks.join('\n\n'));
  }

  for (const name of ['query', 'international']) {
    const blockPattern = new RegExp(`\\/\\* build:${name}:start \\*\\/[\\s\\S]*?\\/\\* build:${name}:end \\*\\/`, 'g');
    core = core.replace(blockPattern, '');
  }

  return { core, sections };
}

async function minifyAsset(assetName, content) {
  const ext = path.extname(assetName).toLowerCase();
  if (ext === '.css') {
    const result = await esbuild.transform(content.toString('utf8'), {
      loader: 'css',
      minify: true
    });
    return Buffer.from(result.code, 'utf8');
  }

  if (ext === '.js') {
    const result = await esbuild.transform(content.toString('utf8'), {
      loader: 'js',
      minify: true,
      target: 'es2020'
    });
    return Buffer.from(result.code, 'utf8');
  }

  return content;
}

function injectExtraStylesheets(html, extras, manifest) {
  if (!extras.length) {
    return html;
  }

  let nextHtml = html;
  for (const assetName of extras) {
    const fingerprintedRef = manifest.get(`/assets/${assetName}`) || manifest.get(`assets/${assetName}`);
    if (!fingerprintedRef) {
      continue;
    }

    const linkTag = `    <link rel="stylesheet" href="${fingerprintedRef}">`;
    nextHtml = nextHtml.replace(
      /(<link rel="stylesheet" href="[^"]*styles\.[^"]+\.css">)/,
      `$1\n${linkTag}`
    );
  }

  return nextHtml;
}

async function rasterizeShareCard(svgName) {
  const svgPath = path.join(assetSourceDir, svgName);
  const pngName = svgName.replace(/\.svg$/i, '.png');
  const pngBuffer = await sharp(svgPath, { density: 144 })
    .resize(1200, 630)
    .png()
    .toBuffer();
  await writeFile(path.join(assetOutputDir, pngName), pngBuffer);
  return pngName;
}

await rm(outputDir, { recursive: true, force: true });
await mkdir(outputDir, { recursive: true });
await mkdir(assetOutputDir, { recursive: true });

for (const entry of staticEntries) {
  await cp(path.join(repoRoot, entry), path.join(outputDir, entry), { recursive: true });
}

await rm(assetOutputDir, { recursive: true, force: true });
await mkdir(assetOutputDir, { recursive: true });
await cp(path.join(assetSourceDir, 'fonts'), path.join(assetOutputDir, 'fonts'), { recursive: true });
await cp(path.join(assetSourceDir, 'noise.svg'), path.join(assetOutputDir, 'noise.svg'));
const shareSvgNames = (await readdir(assetSourceDir)).filter((name) => name.startsWith('share-') && name.endsWith('.svg'));
for (const svgName of shareSvgNames) {
  await cp(path.join(assetSourceDir, svgName), path.join(assetOutputDir, svgName));
  await rasterizeShareCard(svgName);
}

const fullCssSource = await readFile(path.join(assetSourceDir, 'styles.css'), 'utf8');
const { core: stylesCoreSource, sections: cssSections } = splitMarkedCss(fullCssSource);

const assetContents = new Map();
for (const assetName of fingerprintedAssets) {
  let rawContent;
  if (assetName === 'styles.css') {
    rawContent = Buffer.from(stylesCoreSource, 'utf8');
  } else if (assetName === 'styles-query.css') {
    rawContent = Buffer.from(cssSections.get('query'), 'utf8');
  } else if (assetName === 'styles-international.css') {
    rawContent = Buffer.from(cssSections.get('international'), 'utf8');
  } else {
    rawContent = await readFile(path.join(assetSourceDir, assetName));
  }
  assetContents.set(assetName, await minifyAsset(assetName, rawContent));
}

const chartsAssetName = fingerprintName('charts.js', assetContents.get('charts.js'));
const configContent = assetContents.get('config.js').toString('utf8').replaceAll(
  '__CHARTS_ASSET_URL__',
  `/assets/${chartsAssetName}`
);
assetContents.set('config.js', Buffer.from(configContent, 'utf8'));

const assetManifest = new Map();
const assetFingerprints = new Map();
for (const assetName of fingerprintedAssets) {
  const content = assetContents.get(assetName);
  const outputName = fingerprintName(assetName, content);
  assetFingerprints.set(assetName, outputName);
  assetManifest.set(`/assets/${assetName}`, `/assets/${outputName}`);
  assetManifest.set(`assets/${assetName}`, `assets/${outputName}`);
}

for (const assetName of fingerprintedAssets) {
  await writeFile(path.join(assetOutputDir, assetFingerprints.get(assetName)), assetContents.get(assetName));
}

for (const htmlEntry of htmlEntries) {
  const htmlPath = path.join(outputDir, htmlEntry);
  let html = await readFile(htmlPath, 'utf8');

  for (const [originalRef, fingerprintedRef] of assetManifest.entries()) {
    html = html.split(originalRef).join(fingerprintedRef);
  }

  html = injectExtraStylesheets(html, htmlExtraStylesheets[htmlEntry] || [], assetManifest);
  await writeFile(htmlPath, html, 'utf8');
}
