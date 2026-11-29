const escapeXml = value => String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

function dependencyValue(snapshot, consumer, provider, kind) {
  const row = snapshot.features.indexOf(consumer), column = snapshot.features.indexOf(provider);
  return row < 0 || column < 0 ? null : kind === 'declared_matrix' ? snapshot.dependency_matrix[row][column] - snapshot.private_matrix[row][column] : snapshot[kind][row][column];
}

function matrixPanel(snapshot, features, kind, label, subtitle, origin, color) {
  const pitch = 13, left = origin + 156, top = 133;
  const output = [
    `<text class="heading" x="${origin}" y="76">${escapeXml(label)}</text>`,
    `<text class="note" x="${origin}" y="96">${escapeXml(subtitle)}</text>`,
  ];
  for (const [index, feature] of features.entries()) {
    const center = top + index * pitch + pitch / 2;
    output.push(`<text class="label" x="${left - 7}" y="${center + 3.5}" text-anchor="end">${index + 1}. ${escapeXml(feature)}</text>`);
    output.push(`<text class="number" x="${left + index * pitch + pitch / 2}" y="${top - 8}" text-anchor="middle">${index + 1}</text>`);
    for (const [column, provider] of features.entries()) {
      const count = dependencyValue(snapshot, feature, provider, kind);
      const diagonal = index === column;
      const fill = diagonal ? '#17233d' : count === null ? '#e9edf1' : count > 0 ? color : '#ffffff';
      const opacity = diagonal || !count ? 1 : Math.min(1, 0.45 + Math.log2(count + 1) * 0.11);
      const description = diagonal ? `${feature}: feature ownership boundary` : count === null ? 'Feature was co-located or absent in this source snapshot' : `${feature} consumes ${provider}: ${count} static references`;
      output.push(`<rect x="${left + column * pitch}" y="${top + index * pitch}" width="${pitch}" height="${pitch}" fill="${fill}" fill-opacity="${opacity}" stroke="#d8dfe7" stroke-width="0.45"><title>${escapeXml(description)}</title></rect>`);
    }
  }
  return output.join('\n');
}

export function architectureSvg(report) {
  const features = report.after.order.map(index => report.after.features[index - 1]);
  const panelWidth = 156 + features.length * 13 + 29;
  const width = panelWidth * 3 + 40, height = 133 + features.length * 13 + 124;
  const lines = [
    `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" role="img" aria-labelledby="title description">`,
    '<title id="title">Cordis.jl feature dependency structure matrices</title>',
    '<desc id="description">Rows consume columns. Dark diagonal cells identify individual features. Red cells are references to another feature’s private implementation; blue cells are declared protocol dependencies. Grey cells indicate features not separated in the baseline. Public declarations do not prove behavioral independence.</desc>',
    '<style>text{font-family:system-ui,-apple-system,BlinkMacSystemFont,Segoe UI,sans-serif;fill:#17233d}.title{font-size:22px;font-weight:650}.heading{font-size:16px;font-weight:650}.note{font-size:11px;fill:#49566c}.label{font-size:10px}.number{font-size:8px}.foot{font-size:12px;fill:#49566c}</style>',
    `<rect width="${width}" height="${height}" fill="white"/>`,
    '<text class="title" x="20" y="32">Feature ownership and dependencies</text>',
    '<text class="note" x="20" y="51">Rows consume columns. All panels use the same feature order. Hover a cell for its reference count.</text>',
    matrixPanel(report.before, features, 'private_matrix', 'Before: private implementation references', `${report.before.summary.private_cross_feature_references} cross-feature references`, 20, '#bc3f48'),
    matrixPanel(report.after, features, 'private_matrix', 'After: private implementation references', `${report.after.summary.private_cross_feature_references} cross-feature references`, 20 + panelWidth, '#bc3f48'),
    matrixPanel(report.after, features, 'declared_matrix', 'After: declared feature dependencies', `${report.after.summary.declared_cross_feature_references} declared references; dependencies remain visible`, 20 + panelWidth * 2, '#4276a8'),
    `<text class="foot" x="20" y="${height - 78}">Diagonal = one feature’s internals · Red = implementation leakage candidate · Blue = declared protocol · Grey = co-located or absent in baseline</text>`,
    `<text class="foot" x="20" y="${height - 56}">A diagonal private-reference matrix does not imply a diagonal dependency graph. Native method extensions are attributed to their declared protocol owner.</text>`,
    `<text class="foot" x="20" y="${height - 34}">State ownership, callback effects, and replacement independence require the accompanying benchmark observations and manual boundary review.</text>`,
    `<text class="note" x="20" y="${height - 14}">Source: ${escapeXml(report.source_revision)} · Baseline: ${escapeXml(report.baseline_revision)} · Generated from Julia syntax and benchmark/architecture.json</text>`,
    '</svg>',
  ];
  return lines.join('\n') + '\n';
}
