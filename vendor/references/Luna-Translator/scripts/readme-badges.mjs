#!/usr/bin/env node
// Render the README ranking cards, buttons and ranking table from docs/rankings.json.
//
//   node scripts/readme-badges.mjs            write SVGs under docs/assets/badges and update the READMEs
//   node scripts/readme-badges.mjs refresh    re-check GitHub topic ranks and GitHub Trending, then write
//   node scripts/readme-badges.mjs import <file>  merge the local monitor export, then generate
//   node scripts/readme-badges.mjs --check    exit 1 when generated files are out of date (used in CI)
//
// The repository refresh checks GitHub. Import verified Trendshift records from the monitor export.
// See docs/rankings.md for the update routine.
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DATA = 'docs/rankings.json';
const ASSETS = 'docs/assets/badges';
const args = process.argv.slice(2);
const CHECK = args.includes('--check');
const [command, input] = args.filter((arg) => arg !== '--check');

const FONT = "-apple-system,BlinkMacSystemFont,'Segoe UI','PingFang SC','Microsoft YaHei','Noto Sans SC',Helvetica,Arial,sans-serif";
const CARD = {
  light: { bg: '#FFFFFF', stroke: '#4A0E99', disc: '#F1EBFB', rank: '#4A0E99', top: '#6B4FA8', main: '#432787' },
  dark: { bg: '#161B22', stroke: '#8957E5', disc: '#2A1F45', rank: '#D2A8FF', top: '#A38BD8', main: '#E2D4FF' },
};
const MEDAL_CARDS = {
  1: {
    light: { bg: '#FFFAED', stroke: '#A96C0C', disc: '#F9E1A4', rank: '#805000', top: '#7B5311', main: '#583D07' },
    dark: { bg: '#241C0D', stroke: '#D5A746', disc: '#523A0C', rank: '#FFDD8F', top: '#E5C270', main: '#FAEBC6' },
  },
  2: {
    light: { bg: '#F7F9FC', stroke: '#6D798C', disc: '#DCE3EE', rank: '#354256', top: '#506078', main: '#334155' },
    dark: { bg: '#1A212B', stroke: '#A9B6CA', disc: '#354357', rank: '#E5EDF8', top: '#BECADE', main: '#EEF3FA' },
  },
  3: {
    light: { bg: '#FFF6F0', stroke: '#A75035', disc: '#F3D2BF', rank: '#813A24', top: '#8F4935', main: '#69351F' },
    dark: { bg: '#291D18', stroke: '#CF905F', disc: '#55362B', rank: '#FFD1AD', top: '#EDB38F', main: '#F9DDCB' },
  },
};
const RECORD_CARD = {
  height: 44, radius: 8, rankX: 22, rankRadius: 13, rankSize: 15, multiRankSize: 12,
  textX: 44, topY: 16, topSize: 8, mainY: 32, mainSize: 12, padding: 12, minWidth: 238,
};
const HERO_CARD = {
  height: 55, radius: 10, rankX: 31, rankRadius: 17, rankSize: 19, multiRankSize: 15,
  textX: 58, topY: 22, topSize: 9, mainY: 39, mainSize: 13.5, padding: 16, minWidth: 320,
};
const TOPIC_CARD = {
  ...RECORD_CARD, height: 44, insetY: 3, rankX: 20, rankRadius: 12, rankSize: 13,
  textX: 39, topY: 19, topSize: 11.5, topWeight: 700, topLetterSpacing: 0,
  mainY: 32, mainSize: 11.5, padding: 9, minWidth: 145,
};
const FIRST_PLACE_MEDAL = { rank: 1, rankLabel: '#1', layout: { ...HERO_CARD, mainY: 25, topY: 41 } };
const BUTTON = {
  primary: {
    light: { bg: '#1F2328', fg: '#FFFFFF', stroke: '#1F2328' },
    dark: { bg: '#F0F6FC', fg: '#0D1117', stroke: '#F0F6FC' },
  },
  secondary: {
    light: { bg: '#FFFFFF', fg: '#1F2328', stroke: '#D1D9E0' },
    dark: { bg: '#212830', fg: '#F0F6FC', stroke: '#3D444D' },
  },
};
const README = {
  zh: {
    file: 'README.zh-CN.md',
    recordsAnchor: '#榜单记录',
    trendshiftDailyBadgeTitle: 'Trendshift 官方成就 · TypeScript 日榜',
    topicRankingTitle: 'GitHub 主题榜 · 按 Star 排序',
    medalHeading: 'GITHUB 主题',
    medalOrder: '按 Star 排序',
    topicFirstPlacesCaption: '多个同声传译相关主题榜单第一',
    topicSummary: (n) => `${n} 个同声传译相关 GitHub 主题榜第一 · 查看全部榜单记录 →`,
    featuredNote: 'Trendshift 官方成就置顶。',
    officialRecord: '官方成就',
    period: { daily: '日榜', weekly: '周榜', monthly: '月榜' },
    all: '全语言',
    head: '| 名次 | 获得时间（UTC） | 徽章 | 说明 |',
    topic: (scope) => `GitHub 主题 · ${scope}`,
    note: '每个榜单展示已核验的历史最佳。按名次从高到低排列，同名次优先展示全站榜，再按获得时间从新到旧。GitHub 主题按累计 Star 排序。',
    footer: '数据来自 [docs/rankings.json](docs/rankings.json)。[榜单维护](docs/rankings.md)',
    generated: '<!-- 由 scripts/readme-badges.mjs 生成，请修改 docs/rankings.json 后重新运行 -->',
  },
  en: {
    file: 'README.md',
    recordsAnchor: '#rankings',
    trendshiftDailyBadgeTitle: 'Official Trendshift achievement · TypeScript daily',
    topicRankingTitle: 'GitHub Topics · Ranked by stars',
    medalHeading: 'GITHUB TOPIC',
    medalOrder: 'BY STARS',
    topicFirstPlacesCaption: 'No. 1 in multiple GitHub topics for simultaneous translation',
    topicSummary: (n) => `#1 across ${n} GitHub topics for speech translation · View all rankings →`,
    featuredNote: 'The official Trendshift achievement appears first.',
    officialRecord: 'Official achievement',
    period: { daily: 'daily', weekly: 'weekly', monthly: 'monthly' },
    all: 'all languages',
    head: '| Rank | Achieved (UTC) | Badge | Notes |',
    topic: (scope) => `GitHub topic · ${scope}`,
    note: 'Each leaderboard shows its best verified rank. For the same rank, all-language boards come first, followed by the newest results. GitHub topics are sorted by total stars.',
    footer: 'Source data in [docs/rankings.json](docs/rankings.json). [Ranking maintenance](docs/rankings.md) (Chinese)',
    generated: '<!-- Generated by scripts/readme-badges.mjs. Edit docs/rankings.json and run it again. -->',
  },
  ja: {
    file: 'README.ja.md',
    recordsAnchor: '#ランキング',
    trendshiftDailyBadgeTitle: 'Trendshift 公式実績 · TypeScript 日間ランキング',
    topicRankingTitle: 'GitHub トピックランキング · スター数順',
    medalHeading: 'GITHUB トピック',
    medalOrder: 'スター数順',
    topicFirstPlacesCaption: '同時通訳に関連する複数の GitHub トピックで第1位',
    topicSummary: (n) => `${n} 件の GitHub トピックランキングで第1位 · ランキング一覧を見る →`,
    featuredNote: 'Trendshift の公式実績を先頭に掲載しています。',
    officialRecord: '公式実績',
    period: { daily: '日間', weekly: '週間', monthly: '月間' },
    all: '全言語',
    head: '| 順位 | 記録日時（UTC） | バッジ | ランキング |',
    topic: (name) => `GitHub トピック · ${name}`,
    note: '各ランキングで確認できた最高順位を掲載しています。同順位の場合は全言語ランキングを優先し、その後は記録日時の新しい順に並べています。GitHub トピックは累計スター数順です。',
    footer: 'データは [docs/rankings.json](docs/rankings.json) を参照してください。[ランキングの更新方法（中国語）](docs/rankings.md)',
    generated: '<!-- scripts/readme-badges.mjs で生成。更新する場合は docs/rankings.json を編集して再実行してください。 -->',
  },
  ko: {
    file: 'README.ko.md',
    recordsAnchor: '#순위-기록',
    trendshiftDailyBadgeTitle: 'Trendshift 공식 기록 · TypeScript 일간 순위',
    topicRankingTitle: 'GitHub 토픽 순위 · 스타 수 기준',
    medalHeading: 'GITHUB 토픽',
    medalOrder: '스타 수 기준',
    topicFirstPlacesCaption: '동시 통역 관련 여러 GitHub 토픽에서 1위',
    topicSummary: (n) => `${n}개 GitHub 토픽 순위 1위 · 전체 순위 기록 보기 →`,
    featuredNote: 'Trendshift 공식 기록을 맨 위에 표시합니다.',
    officialRecord: '공식 기록',
    period: { daily: '일간', weekly: '주간', monthly: '월간' },
    all: '전체 언어',
    head: '| 순위 | 기록 시각(UTC) | 배지 | 순위표 |',
    topic: (name) => `GitHub 토픽 · ${name}`,
    note: '각 순위표에서 확인된 최고 순위를 표시합니다. 순위가 같으면 전체 언어 순위표를 먼저 표시하고, 그다음에는 최근 기록부터 표시합니다. GitHub 토픽 순위는 누적 스타 수를 기준으로 합니다.',
    footer: '데이터는 [docs/rankings.json](docs/rankings.json)을 참고하세요. [순위 갱신 방법(중국어)](docs/rankings.md)',
    generated: '<!-- scripts/readme-badges.mjs로 생성했습니다. docs/rankings.json을 수정한 뒤 다시 실행하세요. -->',
  },
  de: {
    file: 'README.de.md',
    recordsAnchor: '#ranglisten',
    trendshiftDailyBadgeTitle: 'Offizielle Trendshift-Auszeichnung · TypeScript-Tagesrangliste',
    topicRankingTitle: 'GitHub-Themen · Nach Stars sortiert',
    medalHeading: 'GITHUB-THEMA',
    medalOrder: 'NACH STARS',
    topicFirstPlacesCaption: 'Platz 1 in mehreren GitHub-Themen zum Simultandolmetschen',
    topicSummary: (n) => `Platz 1 in ${n} GitHub-Themen · Alle Ranglisten ansehen →`,
    featuredNote: 'Die offizielle Trendshift-Auszeichnung steht an erster Stelle.',
    officialRecord: 'Offizielle Auszeichnung',
    period: { daily: 'Tagesrangliste', weekly: 'Wochenrangliste', monthly: 'Monatsrangliste' },
    all: 'Alle Sprachen',
    head: '| Platz | Erreicht (UTC) | Abzeichen | Rangliste |',
    topic: (name) => `GitHub-Thema · ${name}`,
    note: 'Jede Rangliste zeigt die beste bestätigte Platzierung. Bei Gleichstand haben sprachübergreifende Ranglisten Vorrang, danach folgen die neueren Ergebnisse. GitHub-Themen sind nach der Gesamtzahl der Stars sortiert.',
    footer: 'Datenquelle [docs/rankings.json](docs/rankings.json). [Ranglisten pflegen (Chinesisch)](docs/rankings.md)',
    generated: '<!-- Mit scripts/readme-badges.mjs generiert. Zum Aktualisieren docs/rankings.json bearbeiten und das Skript erneut ausführen. -->',
  },
};
const BUTTONS = [
  { file: 'cta-try', kind: 'primary', label: '在线体验 →' },
  { file: 'cta-api', kind: 'secondary', label: 'API 快速开始', go: true },
  { file: 'cta-try-en', kind: 'primary', label: 'Try online →' },
  { file: 'cta-api-en', kind: 'secondary', label: 'API Quickstart', go: true },
];
const PERIOD_ORDER = { monthly: 0, weekly: 1, daily: 2 };
const PERIOD_WORD = { daily: 'Day', weekly: 'Week', monthly: 'Month' };
const PEAK_PERIOD = { daily: 'Daily', weekly: 'Weekly', monthly: 'Monthly' };
const RECORD_SOURCE_ORDER = ['trendshift', 'github', 'topic'];
const TOPIC_BADGE_PREFIX = 'Repository Of';

const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const mdCell = (s) => String(s).replace(/\|/g, '\\|');
const topicUrl = (topic) => `https://github.com/topics/${topic}?o=desc&s=stars`;

// Generous advance-width estimate (in em) so text never overflows on narrower system fonts.
function textWidth(text, size, letterSpacing = 0) {
  let em = 0;
  for (const ch of text) {
    if (/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}＀-￯]/u.test(ch)) em += 1;
    else if (/[A-Z#@MWmw]/.test(ch)) em += 0.74;
    else if (/[a-z0-9]/.test(ch)) em += 0.6;
    else if (ch === ' ') em += 0.3;
    else em += 0.4;
  }
  return em * size + letterSpacing * [...text].length;
}

function cardWidth(cards, layout) {
  const topLetterSpacing = layout.topLetterSpacing ?? 0.8;
  return Math.max(layout.minWidth, ...cards.map(({ top, main }) =>
    Math.ceil(layout.textX + Math.max(textWidth(main, layout.mainSize), textWidth(top, layout.topSize, topLetterSpacing)) + layout.padding)));
}

function cardSvg({ rank, rankLabel = String(rank), top, main, title }, width, layout, c) {
  const {
    height, radius, insetY = 0, rankX, rankRadius, rankSize, multiRankSize,
    textX, topY, topSize, topWeight = 600, topLetterSpacing = 0.8, mainY, mainSize,
  } = layout;
  const fontSize = rank >= 10 ? multiRankSize : rankSize;
  const topFill = topWeight === 700 ? c.main : c.top;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" role="img" aria-label="${esc(title)}">
  <title>${esc(title)}</title>
  <rect x="0.5" y="${insetY + 0.5}" width="${width - 1}" height="${height - 2 * insetY - 1}" rx="${radius}" fill="${c.bg}" stroke="${c.stroke}"/>
  <circle cx="${rankX}" cy="${height / 2}" r="${rankRadius}" fill="${c.disc}"/>
  <text x="${rankX}" y="${Math.round(height / 2 + fontSize / 3)}" text-anchor="middle" font-family="${FONT}" font-size="${fontSize}" font-weight="700" fill="${c.rank}">${esc(rankLabel)}</text>${top ? `
  <text x="${textX}" y="${topY}" font-family="${FONT}" font-size="${topSize}" font-weight="${topWeight}" letter-spacing="${topLetterSpacing}" fill="${topFill}">${esc(top)}</text>` : ''}
  <text x="${textX}" y="${mainY}" font-family="${FONT}" font-size="${mainSize}" font-weight="700" fill="${c.main}">${esc(main)}</text>
</svg>
`;
}

function linkedCard(file, title, width, height, url) {
  return `<a href="${esc(url)}"><picture><source media="(prefers-color-scheme: dark)" srcset="${file}-dark.svg" /><img src="${file}.svg" alt="${esc(title)}" width="${width}" height="${height}" /></picture></a>`;
}

function writeCard(outputs, card, width, layout) {
  const palette = MEDAL_CARDS[card.rank] ?? CARD;
  outputs.set(`${card.file}.svg`, cardSvg(card, width, layout, palette.light));
  outputs.set(`${card.file}-dark.svg`, cardSvg(card, width, layout, palette.dark));
  return linkedCard(card.file, card.title, width, layout.height, card.url);
}

function writeTopicMedal(outputs, { file, title, label, url }, width, lang) {
  const height = Math.round(width * 146 / 624);
  const { medalHeading, medalOrder } = README[lang];
  const languageTag = lang === 'zh' ? 'zh-CN' : lang;
  const labelSize = lang === 'de' ? 27 : 30;
  const font = {
    en: 'Arial, Helvetica, sans-serif',
    ja: `'Hiragino Sans','Yu Gothic','Noto Sans JP',${FONT}`,
    ko: `'Apple SD Gothic Neo','Malgun Gothic','Noto Sans KR',${FONT}`,
  }[lang] ?? FONT;
  for (const theme of ['light', 'dark']) {
    const colors = theme === 'dark' ? CARD.dark : {
      bg: '#FFFFFF', stroke: '#4A1699', top: '#6551A7', main: '#432787',
    };
    const suffix = theme === 'dark' ? '-dark' : '';
    outputs.set(`${file}${suffix}.svg`, `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}"
     viewBox="0 -7 624 146" xml:lang="${languageTag}" role="img" aria-labelledby="badge-title">
  <title id="badge-title">${esc(title)}</title>
  <defs>
    <linearGradient id="gold-edge" x2=".85" y2="1" gradientUnits="objectBoundingBox">
      <stop stop-color="#fff1ad"/>
      <stop offset=".48" stop-color="#d49b33"/>
      <stop offset="1" stop-color="#915919"/>
    </linearGradient>
    <linearGradient id="gold-face" x2=".85" y2="1" gradientUnits="objectBoundingBox">
      <stop stop-color="#fff2b0"/>
      <stop offset=".56" stop-color="#f5ce62"/>
      <stop offset="1" stop-color="#d78e26"/>
    </linearGradient>
  </defs>
  <rect x="1.2" y="1.2" width="621.6" height="129.6" rx="25"
        fill="${colors.bg}" stroke="${colors.stroke}" stroke-width="2.4"/>
  <g aria-hidden="true" transform="translate(38 26)">
    <path d="M1 6 17 2 32 30 22 43Z" fill="#4B2E89"/>
    <path d="M47 2 63 6 43 43 32 30Z" fill="#4B2E89"/>
    <path d="m8 4 4-1 17 30-3 4ZM52 3l4 1-18 33-3-4Z" fill="#A89AEB"/>
    <rect x="25" y="30" width="14" height="10" rx="4"
          fill="#F7D674" stroke="#9C661D" stroke-width="1.7"/>
    <circle cx="32" cy="56" r="24" fill="url(#gold-edge)" stroke="#99611C" stroke-width="1.7"/>
    <circle cx="32" cy="56" r="19.2" fill="url(#gold-face)" stroke="#FFF0A6" stroke-width="1.05"/>
    <path d="M19.5 49.5a14.5 14.5 0 0 1 12.1-7.4" fill="none" stroke="#FFF8CF" stroke-width="1.55" stroke-linecap="round"/>
    <text x="32" y="63.5" fill="#694316" text-anchor="middle" font-family="Arial, Helvetica, sans-serif"
          font-size="22" font-weight="800">#1</text>
  </g>
  <g font-family="${font}">
    <g aria-hidden="true" transform="translate(113 21)" fill="none" stroke="${colors.top}"
       stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
      <path d="M1 7.5h14l-2-2m2 2-2 2M15 14.5H1l2-2m-2 2 2 2"/>
    </g>
    <text x="137" y="36" fill="${colors.top}" font-size="17" font-weight="700" letter-spacing="1.55">
      ${esc(medalHeading)}<tspan fill="${colors.main}" letter-spacing=".2"> · ${esc(medalOrder)}</tspan>
    </text>
    <text x="112" y="67" fill="${colors.main}" font-size="27" font-weight="700">${TOPIC_BADGE_PREFIX}</text>
    <text x="112" y="100" fill="${colors.main}" font-size="${labelSize}" font-weight="700">${esc(label)}</text>
  </g>
</svg>
`);
  }
  return linkedCard(file, title, width, height, url);
}

function buttonSvg({ label, kind, go }, theme) {
  const c = BUTTON[kind][theme];
  const logo = go ? 30 : 0;
  const width = Math.ceil(40 + logo + textWidth(label, 14));
  const goMark = go ? `<text x="18" y="25.5" font-family="${FONT}" font-size="14" font-weight="800" font-style="italic" fill="#00ADD8">GO</text>\n  ` : '';
  return {
    width,
    svg: `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="40" viewBox="0 0 ${width} 40" role="img" aria-label="${esc(go ? `Go ${label}` : label)}">
  <title>${esc(go ? `Go ${label}` : label)}</title>
  <rect x="0.5" y="0.5" width="${width - 1}" height="39" rx="8" fill="${c.bg}" stroke="${c.stroke}"/>
  ${goMark}<text x="${(width + logo) / 2}" y="25.5" text-anchor="middle" font-family="${FONT}" font-size="14" font-weight="600" fill="${c.fg}">${esc(label)}</text>
</svg>
`,
  };
}

function fmtDate(iso) {
  const d = new Date(`${iso}T00:00:00Z`);
  return d.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC' }).toUpperCase();
}

function pickTrending(list) {
  const pinned = list.find((e) => e.featured);
  if (pinned) return pinned;
  return [...list].sort((a, b) => a.rank - b.rank
    || PERIOD_ORDER[a.period] - PERIOD_ORDER[b.period]
    || (a.scope === 'all' ? 0 : 1) - (b.scope === 'all' ? 0 : 1)
    || b.date.localeCompare(a.date))[0];
}

function trendingCard(entry) {
  if (!entry) return null;
  const word = PERIOD_WORD[entry.period];
  const isTrendshift = entry.source === 'trendshift';
  const scope = entry.scope === 'all' ? 'All-Language' : entry.scope;
  const repositoryName = entry.scope === 'all' ? `Repository of the ${word}` : `${entry.scope} Repo of the ${word}`;
  const name = isTrendshift ? `${scope} ${PEAK_PERIOD[entry.period]} Peak` : repositoryName;
  const source = isTrendshift ? 'TRENDSHIFT SNAPSHOT' : 'GITHUB TRENDING';
  const top = `${source} · ${fmtDate(entry.date)}`;
  if (entry.rank === 1) {
    return { ...FIRST_PLACE_MEDAL, top, main: name, title: `${name} · ${top} · #1`, url: entry.url };
  }
  const main = `#${entry.rank} ${name}`;
  return { rank: entry.rank, top, main, title: `${top} ${main}`, url: entry.url };
}

function topicBadges(lang, topics, outputs) {
  const ranked = topics.filter(({ rank }) => Number.isInteger(rank) && rank >= 1 && rank <= 3);
  const firsts = ranked.filter(({ rank }) => rank === 1);
  const featured = firsts.length
    ? firsts.sort((a, b) => (b.checkedAt ?? '').localeCompare(a.checkedAt ?? ''))
    : ranked.sort((a, b) => a.rank - b.rank).slice(0, 1);
  const cards = featured.map(({ topic, name, rank }) => {
    const label = topicLabel(name, topic, lang);
    return {
      file: `${ASSETS}/topic-${topic}-${lang}`,
      title: topicBadgeTitle(label, rank, lang),
      rank, rankLabel: `#${rank}`, label, url: topicUrl(topic),
      top: TOPIC_BADGE_PREFIX,
      main: label,
    };
  });
  const width = cardWidth(cards, TOPIC_CARD);
  return cards.map((card) => {
    if (card.rank === 1) return writeTopicMedal(outputs, card, 176, lang);
    return writeCard(outputs, card, width, TOPIC_CARD);
  });
}

function trendshiftDailyBadge(lang, id, width) {
  const achievementsUrl = `https://trendshift.io/repositories/${id}#achievements`;
  const badgeUrl = `https://trendshift.io/api/badge/trendshift/repositories/${id}/daily?language=TypeScript`;
  return `<a href="${achievementsUrl}"><img src="${badgeUrl}" alt="${esc(README[lang].trendshiftDailyBadgeTitle)}" width="${width}" /></a>`;
}

function heroBlock(lang, trending, firstTopicCount) {
  const t = README[lang];
  const lines = [t.generated];
  if (trending || firstTopicCount > 0) {
    lines.push('<p align="center">');
    if (trending) lines.push(`  ${trending}`);
    if (trending && firstTopicCount > 0) lines.push('  <br />');
    if (firstTopicCount > 0) {
      lines.push(`  <sub><a href="${t.recordsAnchor}">${t.topicSummary(firstTopicCount)}</a></sub>`);
    }
    lines.push('</p>');
  }
  return lines.join('\n');
}

function topicRecord(topic) {
  return {
    date: topic.checkedAt, source: 'topic', period: 'stars', scope: topic.topic,
    rank: topic.rank, url: topicUrl(topic.topic),
  };
}

function historyEntries(data) {
  return data.recordHistory ?? [...data.trending, ...data.topics.map(topicRecord)];
}

function boardKey(row) {
  return [row.source, row.period, row.scope.toLowerCase()].join('/');
}

function addBest(history, row) {
  if (!Number.isInteger(row.rank)) return;
  const key = boardKey(row);
  if (!history.some((entry) => boardKey(entry) === key && entry.rank !== null && entry.rank <= row.rank)) {
    history.push(row);
  }
}

function recordGroups(entries) {
  const ranked = entries.filter((row) => Number.isInteger(row.rank) && row.rank > 0);
  const dayRank = (row) => [boardKey(row), row.date, row.rank].join('/');
  const withTimestamp = new Set(ranked.filter((row) => row.observedAt).map(dayRank));
  const groups = new Map();
  ranked.sort((a, b) => (a.observedAt ?? a.date).localeCompare(b.observedAt ?? b.date));
  for (const row of ranked) {
    if (!row.observedAt && withTimestamp.has(dayRank(row))) continue;
    const history = groups.get(boardKey(row)) ?? [];
    if (!history.length || row.rank < history.at(-1).rank) {
      history.push(row);
      groups.set(boardKey(row), history);
    }
  }
  return [...groups.values()].sort((a, b) =>
    RECORD_SOURCE_ORDER.indexOf(a[0].source) - RECORD_SOURCE_ORDER.indexOf(b[0].source)
    || a.at(-1).rank - b.at(-1).rank
    || boardKey(a[0]).localeCompare(boardKey(b[0])));
}

function topicLabel(names, scope, lang) {
  const label = names?.[lang] ?? names?.en;
  return label && label !== scope ? label : scope.replaceAll('-', ' ').replace(/\b[a-z]/g, (ch) => ch.toUpperCase());
}

function topicBadgeTitle(label, rank, lang) {
  return `#${rank} ${TOPIC_BADGE_PREFIX} ${label} · ${README[lang].topicRankingTitle}`;
}

function boardName(lang, entry) {
  const t = README[lang];
  if (entry.source === 'topic') return t.topic(entry.scope);
  const source = entry.source === 'trendshift' ? 'Trendshift' : 'GitHub Trending';
  const scope = entry.scope === 'all' ? t.all : entry.scope;
  return `${source} ${t.period[entry.period]} · ${scope}`;
}

function recordDate(entry) {
  return entry.observedAt?.replace('T', ' ').replace(/Z$/, '') ?? entry.snapshot?.replace(/ UTC$/, '') ?? entry.date;
}

function recordBadge(entry, topicNames, lang) {
  const scope = entry.scope.toLowerCase().replace(/[^a-z0-9-]/gu, (ch) => `_${ch.codePointAt(0).toString(16)}_`);
  const file = `${ASSETS}/rankings/${entry.source}-${entry.period}-${scope}-${entry.rank}`;
  if (entry.source === 'topic') {
    const label = topicLabel(topicNames.get(entry.scope), entry.scope, lang);
    return {
      file: lang === 'en' ? file : `${file}-${lang}`,
      title: topicBadgeTitle(label, entry.rank, lang), url: entry.url, rank: entry.rank,
      top: TOPIC_BADGE_PREFIX, main: label,
    };
  }
  const title = `${boardName(lang, entry)} #${entry.rank}`;
  const source = entry.source === 'trendshift' ? 'TRENDSHIFT' : 'GITHUB TRENDING';
  const main = entry.scope === 'all' ? 'All languages' : entry.scope;
  return { file, title, url: entry.url, rank: entry.rank, top: `${source} · ${entry.period.toUpperCase()}`, main };
}

function rankingRecords(data) {
  const allLanguages = (entry) => entry.source !== 'topic' && entry.scope === 'all';
  const officialDate = data.trendshift?.repositoryId && data.trendshift.officialDailyTypeScriptDate;
  const records = recordGroups(historyEntries(data)).map((history) => {
    const best = history.at(-1);
    const featured = officialDate && best.rank === 1 && boardKey(best) === 'trendshift/daily/typescript';
    return { ...best, officialDate: featured ? officialDate : null };
  });
  records.sort((a, b) => Number(Boolean(b.officialDate)) - Number(Boolean(a.officialDate))
    || a.rank - b.rank
    || Number(allLanguages(b)) - Number(allLanguages(a))
    || recordDate(b).localeCompare(recordDate(a))
    || boardKey(a).localeCompare(boardKey(b)));
  return records;
}

function recordsBlock(lang, records, trendshiftId, topicNames, width, outputs) {
  const t = README[lang];
  const note = records[0]?.officialDate ? `${t.featuredNote} ${t.note}` : t.note;
  const rows = [t.generated, '', note, '', t.head, '|---:|---|---|---|'];
  for (const entry of records) {
    const card = recordBadge(entry, topicNames, entry.source === 'topic' ? lang : 'en');
    let badge;
    if (entry.officialDate) badge = trendshiftDailyBadge(lang, trendshiftId, 230);
    else if (entry.source === 'topic' && entry.rank === 1) {
      badge = writeTopicMedal(outputs, { ...card, label: card.main }, width, lang);
    } else {
      badge = writeCard(outputs, card, Math.max(width, cardWidth([card], RECORD_CARD)), RECORD_CARD);
    }
    const description = [boardName(lang, entry), entry.officialDate && t.officialRecord].filter(Boolean).join(' · ');
    rows.push(`| **#${entry.rank}** | ${entry.officialDate ?? recordDate(entry)} | ${badge} | ${mdCell(description)} |`);
  }
  rows.push('', t.footer);
  return rows.join('\n');
}

function replaceBlock(text, name, body, file) {
  const start = `<!-- ${name}:start -->`;
  const end = `<!-- ${name}:end -->`;
  const i = text.indexOf(start);
  const j = text.indexOf(end);
  if (i < 0 || j < i) throw new Error(`${file}: missing ${start} … ${end}`);
  return `${text.slice(0, i + start.length)}\n${body}\n${text.slice(j)}`;
}

async function fetchGitHub(url, json) {
  const headers = { 'User-Agent': 'luna-translator-readme-badges', Accept: json ? 'application/vnd.github+json' : 'text/html' };
  if (json && process.env.GITHUB_TOKEN) headers.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`;
  const res = await fetch(url, { headers });
  if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`);
  return json ? res.json() : res.text();
}

function trendKey(entry) {
  return `${entry.date}/${boardKey(entry)}`;
}

function mergeTrending(existing, incoming) {
  const records = new Map(existing.map((entry) => [trendKey(entry), entry]));
  for (const row of incoming) {
    const key = trendKey(row);
    const current = records.get(key);
    if (!current || row.rank < current.rank) records.set(key, { ...current, ...row });
  }
  return [...records.values()];
}

async function importRecords(data, file) {
  if (!file) throw new Error('Usage: node scripts/readme-badges.mjs import <file>');
  const incoming = JSON.parse(await readFile(file, 'utf8'));
  if (incoming.repo !== data.repo || !Array.isArray(incoming.recordHistory)) {
    throw new Error(`${file}: expected a monitor export for ${data.repo}`);
  }
  data.recordHistory = recordGroups([...historyEntries(data), ...incoming.recordHistory]).flat();
  data.trending = mergeTrending(data.trending, incoming.trending ?? []);
  const topics = new Map(data.topics.map((topic) => [topic.topic, topic]));
  for (const row of incoming.topics ?? []) {
    const current = topics.get(row.topic);
    if (!current || row.checkedAt >= current.checkedAt) {
      topics.set(row.topic, { ...row, name: current?.name ?? row.name });
    }
  }
  data.topics = [...topics.values()];
}

async function refresh(data) {
  const today = new Date().toISOString().slice(0, 10);
  const history = [...historyEntries(data)];
  const repo = await fetchGitHub(`https://api.github.com/repos/${data.repo}`, true);
  for (const topic of repo.topics ?? []) {
    if (!data.topics.some((t) => t.topic === topic)) {
      const title = topic.split('-').map((w) => w[0].toUpperCase() + w.slice(1)).join(' ');
      data.topics.push({ topic, name: { zh: title, en: title }, rank: null, checkedAt: today });
      console.log(`new topic ${topic}: add localized names in ${DATA}`);
    }
  }
  for (const t of data.topics) {
    const url = topicUrl(t.topic);
    const page = await fetchGitHub(url, false);
    const names = [...page.matchAll(/<article\b[^>]*>[\s\S]*?<\/article>/g)].flatMap(([article]) => {
      const heading = article.match(/<h3\b[^>]*>([\s\S]*?)<\/h3>/)?.[1] ?? '';
      const links = [...heading.matchAll(/href="\/([^/"?#]+\/[^/"?#]+)"/g)];
      return links.length ? [links.at(-1)[1]] : [];
    });
    if (!names.length) { console.warn(`warning: no repositories parsed from ${url}`); continue; }
    const i = names.findIndex((name) => name.toLowerCase() === data.repo.toLowerCase());
    const rank = i >= 0 ? i + 1 : null;
    if (rank !== t.rank) console.log(`topic ${t.topic}: ${t.rank ?? '-'} -> ${rank ?? '-'}`);
    t.rank = rank;
    const observedAt = new Date().toISOString().replace(/\.\d{3}Z$/, 'Z');
    t.checkedAt = observedAt.slice(0, 10);
    addBest(history, { ...topicRecord(t), observedAt });
  }
  for (const period of ['daily', 'weekly', 'monthly']) {
    for (const scope of ['all', ...(data.trendingLanguages ?? [])]) {
      const url = `https://github.com/trending${scope === 'all' ? '' : `/${scope.toLowerCase()}`}?since=${period}`;
      const html = await fetchGitHub(url, false);
      const names = html.split('<article class="Box-row"').slice(1)
        .map((a) => (a.match(/<h2[^>]*>\s*<a[^>]*href="\/([^"]+)"/) || [])[1]).filter(Boolean);
      if (!names.length) { console.warn(`warning: no repositories parsed from ${url}`); continue; }
      const i = names.findIndex((n) => n.toLowerCase() === data.repo.toLowerCase());
      if (i < 0) continue;
      const observedAt = new Date().toISOString().replace(/\.\d{3}Z$/, 'Z');
      const entry = { date: observedAt.slice(0, 10), source: 'github', period, scope, rank: i + 1, url };
      data.trending = mergeTrending(data.trending, [entry]);
      addBest(history, { ...entry, observedAt });
      console.log(`GitHub Trending ${period} ${scope}: #${i + 1}`);
    }
  }
  data.recordHistory = recordGroups(history).flat();
}

async function main() {
  const dataPath = path.join(root, DATA);
  const data = JSON.parse(await readFile(dataPath, 'utf8'));
  if (command === 'refresh' || command === 'import') {
    if (command === 'refresh') await refresh(data);
    else await importRecords(data, input);
    if (!CHECK) await writeFile(dataPath, `${JSON.stringify(data, null, 2)}\n`);
  }

  const outputs = new Map();
  const trendshiftId = data.trendshift?.repositoryId;
  const snapshot = trendshiftId ? null : trendingCard(pickTrending(data.trending));
  const snapshotBadge = snapshot && writeCard(outputs, { ...snapshot, file: `${ASSETS}/trending` },
    cardWidth([snapshot], HERO_CARD), snapshot.layout ?? HERO_CARD);
  for (const b of BUTTONS) {
    outputs.set(`${ASSETS}/${b.file}.svg`, buttonSvg(b, 'light').svg);
    outputs.set(`${ASSETS}/${b.file}-dark.svg`, buttonSvg(b, 'dark').svg);
  }
  const records = rankingRecords(data);
  const topicNames = new Map(data.topics.map(({ topic, name }) => [topic, name]));
  const width = cardWidth(records.map((entry) => recordBadge(entry, topicNames, 'en')), RECORD_CARD);
  const firstTopicCount = data.topics.filter(({ rank }) => rank === 1).length;
  for (const lang of Object.keys(README)) {
    const file = README[lang].file;
    const trending = trendshiftId ? trendshiftDailyBadge(lang, trendshiftId, 260) : snapshotBadge;
    let text = await readFile(path.join(root, file), 'utf8');
    text = replaceBlock(text, 'rankings:hero', heroBlock(lang, trending, firstTopicCount), file);
    text = replaceBlock(text, 'rankings:records', recordsBlock(lang, records, trendshiftId, topicNames, width, outputs), file);
    outputs.set(file, text);
  }

  const stale = [];
  for (const [rel, content] of outputs) {
    const abs = path.join(root, rel);
    const current = await readFile(abs, 'utf8').catch(() => null);
    if (current === content) continue;
    stale.push(rel);
    if (!CHECK) {
      await mkdir(path.dirname(abs), { recursive: true });
      await writeFile(abs, content);
    }
  }
  if (CHECK && stale.length) {
    console.error(`Out of date: ${stale.join(', ')}\nRun: node scripts/readme-badges.mjs`);
    process.exit(1);
  }
  console.log(stale.length ? `Updated ${stale.join(', ')}` : 'README rankings are up to date');
}

main().catch((err) => { console.error(err.message); process.exit(1); });
