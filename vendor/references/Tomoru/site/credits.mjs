const repo = 'https://github.com/ACAne0320/Tomoru';
const link = /\[([^\]]+)\]\(https:\/\/github\.com\/ACAne0320\/Tomoru\/(issues|pull|commit)\/(\w+)\)(?:\s+by\s+@([A-Za-z0-9-]+))?/g;

const newer = (a, b) => {
  if (a === b) return false;
  if (a === null || b === null) return a === null;
  const x = a.split('.').map(Number), y = b.split('.').map(Number);
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] > y[i];
  return false;
};

export function credits(changelog) {
  const items = [];
  let version = null, item = null, on = false;
  for (const line of changelog.split('\n')) {
    const heading = line.match(/^## (\d+\.\d+\.\d+|Unreleased)$/);
    if (heading) version = heading[1] === 'Unreleased' ? null : heading[1], item = null, on = true;
    else if (on && line.startsWith('- ')) items.push(item = { version, text: line });
    else if (item && line.startsWith('  ')) item.text += ' ' + line.trim();
    else item = null;
  }
  const byId = new Map();
  for (const item of items) {
    const refs = { issues: [], prs: [], commits: [] }, people = [];
    for (const [, , kind, ref, login] of item.text.matchAll(link)) {
      refs[{ issues: 'issues', pull: 'prs', commit: 'commits' }[kind]].push(ref);
      if (login) people.push({ login, id: `${login.toLowerCase()}-${ref}`, reported: kind === 'issues' });
    }
    for (const { login, id, reported } of people) {
      const c = byId.get(id) ?? { id, login, reported, version: item.version, issues: [], prs: [], commits: [] };
      if (newer(c.version, item.version)) c.version = item.version;
      for (const k of ['issues', 'prs', 'commits']) for (const r of refs[k]) if (!c[k].includes(r)) c[k].push(r);
      byId.set(id, c);
    }
  }
  return [...byId.values()].sort((a, b) => (a.version === b.version ? 0 : newer(a.version, b.version) ? -1 : 1));
}

const escape = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const avatar = (login, size) => `<img src="https://avatars.githubusercontent.com/${login}?s=${size * 2}" width="${size}" height="${size}" alt="" loading="lazy">`;
const versions = (list) => [...new Set(list.map((c) => c.version))];

function refs(c) {
  const issues = c.issues.map((n) => `<a href="${repo}/issues/${n}">Issue #${n}</a>`);
  const changes = [...c.prs.map((n) => `<a href="${repo}/pull/${n}">PR #${n}</a>`),
    ...c.commits.map((sha) => `<a href="${repo}/commit/${sha}">${sha}</a>`)];
  return [issues.join(' '), changes.join(' ')].filter(Boolean).join('<span aria-hidden="true">→</span>');
}

export function roll(list, t) {
  return versions(list).map((v) => `<section class="ep"><h2 class="ep-no">${v}</h2>${list.filter((c) => c.version === v).map((c) => `
          <div class="cue">
            <a class="cue-who" href="https://github.com/${c.login}">${avatar(c.login, 20)}<span>${c.login}</span></a>
            <p class="cue-line">${escape(t.credits[c.id])}</p>
            <p class="cue-refs">${refs(c)}</p>
          </div>`).join('')}
        </section>`).join('\n        ');
}

export function people(list, t) {
  const logins = [...new Set(list.map((c) => c.login))];
  return logins.map((login) => `<li class="who" data-name="${login.toLowerCase()}">
            <a class="who-id" href="https://github.com/${login}">${avatar(login, 32)}<span>${login}</span></a>
            <ul>${list.filter((c) => c.login === login).map((c) => `<li><span class="chip">${c.version}</span>${escape(t.credits[c.id])}</li>`).join('')}</ul>
          </li>`).join('\n          ');
}

function ranked(list) {
  const byLogin = new Map();
  for (const c of list) {
    const p = byLogin.get(c.login) ?? { login: c.login, issues: 0, changes: 0, version: c.version };
    if (c.reported) p.issues++;
    else p.changes++;
    if (newer(c.version, p.version)) p.version = c.version;
    byLogin.set(c.login, p);
  }
  return [...byLogin.values()].sort((a, b) => b.issues + b.changes - a.issues - a.changes || (a.version === b.version ? 0 : newer(a.version, b.version) ? -1 : 1));
}

async function picture(login) {
  try {
    const res = await fetch(`https://avatars.githubusercontent.com/${login}?s=112`, { signal: AbortSignal.timeout(10000) });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const type = res.headers.get('content-type') ?? 'image/png';
    return `data:${type};base64,${Buffer.from(await res.arrayBuffer()).toString('base64')}`;
  } catch (e) {
    console.warn(`staff/: no avatar for @${login} (${e.message}), drawing initials`);
    return null;
  }
}

const font = `font-family="-apple-system, BlinkMacSystemFont, 'Segoe UI', system-ui, sans-serif"`;
const W = 800, tileW = 88, tileH = 124, topH = 84, bottomH = 60, perRow = 9, radius = 20, marksPerLine = 7;
const mark = (kind, x, y) => kind === 'change'
  ? `<circle cx="${x}" cy="${y}" r="3.5" fill="#f5a524"/>`
  : `<circle cx="${x}" cy="${y}" r="2.9" fill="none" stroke="#d3cff6" stroke-width="1.5"/>`;

export async function banner(list, max = 30) {
  const all = ranked(list), shown = all.slice(0, max), more = all.length - shown.length;
  const pictures = await Promise.all(shown.map((p) => picture(p.login)));
  const cells = [...shown.map((p, i) => ({ ...p, picture: pictures[i] })), ...(more ? [{ more }] : [])];
  const rowCount = Math.ceil(cells.length / perRow), inRow = Math.ceil(cells.length / rowCount);
  const rows = Array.from({ length: rowCount }, (_, r) => cells.slice(r * inRow, (r + 1) * inRow));
  const H = topH + rows.length * tileH + bottomH, size = 56;
  const stars = [[60, 30], [150, 62], [262, 22], [352, 18], [520, 30], [618, 64], [700, 44], [752, 70]]
    .map(([x, y], i) => `<circle cx="${x}" cy="${y}" r="${i % 3 ? 1 : 1.4}" fill="#fff" opacity="${i % 2 ? 0.45 : 0.75}"/>`).join('');
  const stage = `<defs><linearGradient id="s" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="0" y2="${H}"><stop offset="0" stop-color="#13123a"/><stop offset="1" stop-color="#33215c"/></linearGradient><radialGradient id="g" gradientUnits="userSpaceOnUse" cx="${W / 2}" cy="${H * 1.1}" r="${H * 0.9}"><stop offset="0" stop-color="#f5a524" stop-opacity=".28"/><stop offset="1" stop-color="#f5a524" stop-opacity="0"/></radialGradient></defs>`
    + `<rect width="${W}" height="${H}" rx="${radius}" fill="url(#s)"/><rect width="${W}" height="${H}" rx="${radius}" fill="url(#g)"/>${stars}`
    + `<text x="${W / 2}" y="56" text-anchor="middle" ${font} font-size="13" font-weight="800" letter-spacing="3.9" fill="#f5a524">STAFF</text>`
    + `${mark('change', W / 2 - 42, H - 34)}<text x="${W / 2 - 34}" y="${H - 30}" ${font} font-size="12" fill="#d3cff6" opacity=".8">PR</text>`
    + `${mark('issue', W / 2 + 6, H - 34)}<text x="${W / 2 + 14}" y="${H - 30}" ${font} font-size="12" fill="#d3cff6" opacity=".8">Issue</text>`;
  const svg = (x, y, w, h, body) => `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="${x} ${y} ${w} ${h}">${stage}${body}</svg>\n`;
  const files = [], lines = [];
  rows.forEach((row, ri) => {
    const top = ri === 0 ? 0 : topH + ri * tileH, bottom = ri === rows.length - 1 ? H : topH + (ri + 1) * tileH, h = bottom - top;
    const pad = (W - row.length * tileW) / 2, cy = topH + ri * tileH + 36;
    files.push([`row-${ri}-left.svg`, svg(0, top, pad, h, '')], [`row-${ri}-right.svg`, svg(W - pad, top, pad, h, '')]);
    const line = [{ file: `row-${ri}-left.svg`, w: pad }];
    row.forEach((c, i) => {
      const x0 = pad + i * tileW, cx = x0 + tileW / 2;
      const ring = `<circle cx="${cx}" cy="${cy}" r="${size / 2}" fill="none" stroke="#fff" stroke-opacity=".16" stroke-width="1.5"/>`;
      if (c.more) {
        files.push(['more.svg', svg(x0, top, tileW, h, `${ring}<text x="${cx}" y="${cy + 6}" text-anchor="middle" ${font} font-size="17" font-weight="700" fill="#d3cff6">+${c.more}</text>`)]);
        line.push({ file: 'more.svg', w: tileW });
        return;
      }
      const face = c.picture
        ? `<clipPath id="a"><circle cx="${cx}" cy="${cy}" r="${size / 2}"/></clipPath><image href="${c.picture}" x="${cx - size / 2}" y="${cy - size / 2}" width="${size}" height="${size}" clip-path="url(#a)"/>`
        : `<circle cx="${cx}" cy="${cy}" r="${size / 2}" fill="#4a3a7a"/><text x="${cx}" y="${cy + 8}" text-anchor="middle" ${font} font-size="22" font-weight="700" fill="#fbf3e2">${escape(c.login[0].toUpperCase())}</text>`;
      const marks = [...Array(c.changes).fill('change'), ...Array(c.issues).fill('issue')].slice(0, marksPerLine * 2);
      const dots = marks.map((m, k) => {
        const at = Math.floor(k / marksPerLine), count = Math.min(marksPerLine, marks.length - at * marksPerLine);
        return mark(m, cx + (k % marksPerLine - (count - 1) / 2) * 11, cy + 60 + at * 12);
      }).join('');
      const name = escape(c.login.length > 12 ? c.login.slice(0, 11) + '…' : c.login);
      const file = `${c.login.toLowerCase()}.svg`;
      files.push([file, svg(x0, top, tileW, h, `${face}${ring}<text x="${cx}" y="${cy + 46}" text-anchor="middle" ${font} font-size="11" font-weight="700" fill="#fbf3e2">${name}</text>${dots}`)]);
      line.push({ file, w: tileW, login: c.login });
    });
    line.push({ file: `row-${ri}-right.svg`, w: pad });
    lines.push(line);
  });
  const html = (base, page) => lines.map((line) => line.map((p) => {
    const width = Math.floor((p.w / W) * 100000) / 1000, link = p.login ? 'https://github.com/' + p.login : page;
    return `<a href="${link}"><img align="top" src="${base}/${p.file}" width="${width}%" alt="${p.login ?? ''}"></a>`;
  }).join('')).join('<br>');
  return { files, html };
}
