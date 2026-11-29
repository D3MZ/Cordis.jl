const escapeXml = value => String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

function matrixPanel(matrix, labels, title, subtitle, x, y, pitch, left, columns = labels, unexpected = () => false) {
  const top = y + 64;
  const output = [
    '<text class="heading" x="' + x + '" y="' + (y + 18) + '">' + escapeXml(title) + '</text>',
    '<text class="note" x="' + x + '" y="' + (y + 38) + '">' + escapeXml(subtitle) + '</text>',
  ];
  labels.forEach((label, row) => {
    const center = top + row * pitch + pitch / 2;
    output.push('<text class="label" x="' + (x + left - 7) + '" y="' + (center + 3.5) + '" text-anchor="end">' + (row + 1) + '. ' + escapeXml(label) + '</text>');
    columns.forEach((columnLabel, column) => {
      const count = matrix[row][column];
      const diagonal = row === column;
      const fill = count ? (unexpected(row, column) ? '#ad3434' : diagonal ? '#1d293b' : '#3e73a3') : '#ffffff';
      output.push('<rect x="' + (x + left + column * pitch) + '" y="' + (top + row * pitch) + '" width="' + pitch + '" height="' + pitch + '" fill="' + fill + '" stroke="#dde3e9" stroke-width="0.6"><title>' + escapeXml(label + ' ← ' + columnLabel + ': ' + count) + '</title></rect>');
    });
  });
  columns.forEach((label, column) => output.push('<text class="number" x="' + (x + left + column * pitch + pitch / 2) + '" y="' + (top - 8) + '" text-anchor="middle"><title>' + escapeXml(label) + '</title>' + (column + 1) + '</text>'));
  return output.join('\n');
}
function svg(width, height, title, contents) {
  return [
    '<svg xmlns="http://www.w3.org/2000/svg" width="' + width + '" height="' + height + '" viewBox="0 0 ' + width + ' ' + height + '" role="img">',
    '<title>' + escapeXml(title) + '</title>',
    '<style>text{font-family:system-ui,-apple-system,BlinkMacSystemFont,Segoe UI,sans-serif;fill:#1d293b}.title{font-size:21px;font-weight:650}.heading{font-size:15px;font-weight:600}.note{font-size:11px;fill:#526173}.label{font-size:10px}.number{font-size:8px}</style>',
    '<rect width="' + width + '" height="' + height + '" fill="white"/>',
    contents, '</svg>', '',
  ].join('\n');
}
export function unavailableSvg(title) {
  return svg(590, 96, title, '<text class="heading" x="20" y="32">' + escapeXml(title) + '</text><text class="note" x="20" y="60">Evidence is incomplete. See the report errors.</text>');
}
export function architectureSvg(report) {
  const snapshot = report.after;
  const features = snapshot.features;
  const ownership = features.map(() => features.map(() => 0));
  for (const write of snapshot.field_ownership) {
    const row = features.indexOf(write.feature), column = features.indexOf(write.owner);
    if (row >= 0 && column >= 0) ownership[row][column] += 1;
  }
  const pitch = 13, left = 155, panelWidth = left + features.length * pitch + 28;
  const height = 154 + features.length * pitch, width = 2 * panelWidth + 40;
  const summary = snapshot.summary;
  const text = [
    '<text class="title" x="20" y="29">Feature ownership and dependencies</text>',
    '<text class="note" x="20" y="48">Rows receive changes or consume columns. Dark cells are local ownership; blue cells are cross-feature relations.</text>',
    matrixPanel(ownership, features, 'Resolved state ownership', summary.foreign_field_mutations + ' foreign writes · ' + summary.private_cross_feature_references + ' private cross-feature references', 20, 58, pitch, left),
    matrixPanel(snapshot.dependency_matrix, features, 'Source dependencies', summary.declared_cross_feature_references + ' declared references · ' + summary.private_cross_feature_references + ' private references', 20 + panelWidth, 58, pitch, left),
    '<text class="note" x="20" y="' + (height - 16) + '">' + summary.owned_field_mutations + ' owned writes · ' + summary.unresolved_field_mutations + ' statically unresolved writes · ' + features.length + ' features · ' + summary.files + ' source files</text>',
  ];
  return svg(width, height, 'Source ownership and dependencies', text.join('\n'));
}
export function axiomaticSvg(report) {
  const count = report.requirements.length, pitch = 38, left = 164;
  const width = 590, height = 176 + count * pitch;
  const declared = report.declared_coupling ?? [];
  const unexpected = (row, column) => row !== column && !declared.some(edge => edge.requirement === report.requirements[row] && edge.parameter === report.parameters[column]);
  const unexpectedCount = report.observation_matrix.flatMap((row, index) => row.map((value, column) => Boolean(value) && unexpected(index, column))).filter(Boolean).length;
  const cells = declared.map(edge => edge.requirement + ' ← ' + edge.parameter);
  const text = [
    '<text class="title" x="20" y="30">Measured FR–DP responses</text>',
    '<text class="note" x="20" y="50">Replace one component parameter; observe every requirement.</text>',
    matrixPanel(report.observation_matrix, report.requirements, 'Observed change = 1', 'Rows: requirements · Columns: parameters · ' + unexpectedCount + ' undeclared effects in red', 20, 63, pitch, left, report.parameters, unexpected),
    '<text class="note" x="20" y="' + (height - 32) + '">Declared dependency: ' + escapeXml(cells.join('; ') || 'none') + '</text>',
    '<text class="note" x="20" y="' + (height - 12) + '">Finite replacement observations. Coverage does not include arbitrary callbacks or every host feature.</text>',
  ];
  return svg(width, height, 'Measured functional requirement responses to component replacement', text.join('\n'));
}
