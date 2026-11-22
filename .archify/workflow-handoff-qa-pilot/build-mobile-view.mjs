import { readFileSync, writeFileSync } from 'node:fs';

const directory = new URL('.', import.meta.url);
const workflow = JSON.parse(readFileSync(new URL('candidate.json', directory), 'utf8'));
const nodes = new Map(workflow.nodes.map(node => [node.id, node]));
const lanes = new Map(workflow.lanes.map(lane => [lane.id, lane.label]));
const path = new Set(workflow.mainPath);
const escape = value => String(value).replace(/[&<>"']/g, character => ({
  '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
})[character]);

// Keep the reader on the same steps and transitions as the validated diagram.
const branches = new Map(workflow.mainPath.map(id => [id, []]));
for (const edge of workflow.edges) {
  if (path.has(edge.to)) continue;
  if (!branches.has(edge.from) || workflow.edges.some(next => next.from === edge.to)) {
    throw new Error('The workflow has a branch this reader cannot represent.');
  }
  branches.get(edge.from).push(edge);
}

const steps = workflow.mainPath.map((id, index) => {
  const node = nodes.get(id);
  const previous = workflow.mainPath[index - 1];
  const incoming = workflow.edges.find(edge => edge.from === previous && edge.to === id);
  const branchesFromStep = branches.get(id).map(edge => {
    const target = nodes.get(edge.to);
    return `<aside class="branch" aria-label="${escape(edge.label)}">
          <p><strong>${escape(edge.label.charAt(0).toUpperCase() + edge.label.slice(1))} → ${escape(target.label)}</strong></p>
          <p>${escape(target.sublabel)}</p>
        </aside>`;
  }).join('\n');
  return `<li>${incoming ? `\n        <p class="transition">${escape(incoming.label)}</p>` : ''}
        <h2>${escape(node.label)}</h2>
        <p>${escape(lanes.get(node.lane))} · ${escape(node.sublabel)}</p>${branchesFromStep ? `\n        ${branchesFromStep}` : ''}
      </li>`;
}).join('\n');

const title = workflow.meta.title;
const diagram = workflow.meta.output.split('/').at(-1);
const html = `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${escape(title)}</title>
  <style>
    :root {
      color-scheme: light dark;
      --background: #f2f6f7;
      --text: #142e39;
      --secondary: #3b535f;
      --line: #a6b6c0;
      --accent: #075d64;
      --branch: #f9ebdf;
      --branch-text: #653b26;
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --background: #111d25;
        --text: #edf5f7;
        --secondary: #c0d1d9;
        --line: #516675;
        --accent: #84ded8;
        --branch: #37271f;
        --branch-text: #ffd6b6;
      }
    }
    body { margin: 0; background: var(--background); color: var(--text); font: 1rem/1.45 system-ui, sans-serif; }
    main { max-inline-size: 38rem; margin-inline: auto; padding: 1rem; }
    h1 { font-size: clamp(1.5rem, 5vw, 2.15rem); line-height: 1.12; margin: 0 0 .5rem; text-wrap: balance; }
    h2 { font-size: 1.125rem; line-height: 1.2; margin: 0 0 .16rem; }
    p { margin: 0; color: var(--secondary); }
    a { color: var(--accent); text-underline-offset: .2em; }
    a:focus-visible { outline: 2px solid var(--accent); outline-offset: 4px; }
    header a { display: inline-flex; align-items: center; min-block-size: 44px; }
    ol { margin: .35rem 0 0; padding-inline-start: 1.6rem; }
    li { padding: .5rem 0 .55rem .2rem; border-block-start: 1px solid var(--line); }
    li::marker { color: var(--accent); font-weight: 700; }
    li > p { font-size: .9375rem; text-wrap: pretty; }
    li .transition { color: var(--accent); font-weight: 600; font-size: .875rem; margin-block-end: .2rem; text-transform: capitalize; }
    .branch { margin-block-start: .55rem; padding: .5rem .65rem; border-radius: .5rem; background: var(--branch); }
    .branch p { color: var(--branch-text); font-size: .9375rem; }
  </style>
</head>
<body>
  <main>
    <header>
      <h1>${escape(title)}</h1>
      <a href="${escape(diagram)}">Open interactive Archify diagram</a>
    </header>
    <ol aria-label="Workflow steps">
      ${steps}
    </ol>
  </main>
</body>
</html>
`;

writeFileSync(new URL('handoff-qa-mobile.html', directory), html);
