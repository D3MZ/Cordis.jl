const escapeXml = value => String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

function matrixPanel(matrix, labels, title, subtitle, x, y, pitch, left, columns = labels, unexpected = () => false, uncertain = () => false) {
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
      const unknown = count === null;
      const fill = unknown ? '#e3e7ec' : uncertain(row, column) ? '#f1d18a' : count ? (unexpected(row, column) ? '#ad3434' : diagonal ? '#1d293b' : '#3e73a3') : '#ffffff';
      const cellX = x + left + column * pitch, cellY = top + row * pitch;
      output.push('<rect x="' + cellX + '" y="' + cellY + '" width="' + pitch + '" height="' + pitch + '" fill="' + fill + '" stroke="#dde3e9" stroke-width="0.6"><title>' + escapeXml(label + ' ← ' + columnLabel + ': ' + (unknown ? 'unverified' : count)) + '</title></rect>');
      if (unknown || uncertain(row, column)) output.push('<text class="number" x="' + (cellX + pitch / 2) + '" y="' + (cellY + pitch / 2 + 3) + '" text-anchor="middle">' + (unknown ? '?' : count) + '</text>');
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
  const coverage = new Map(snapshot.ownership_coverage.map(row => [row.feature, row]));
  ownership.forEach((row, index) => row.push(coverage.get(features[index]).unresolved));
  const pitch = 13, left = 155, panelWidth = left + (features.length + 1) * pitch + 28;
  const height = 154 + features.length * pitch, width = 2 * panelWidth + 40;
  const summary = snapshot.summary;
  const text = [
    '<text class="title" x="20" y="29">Feature ownership and dependencies</text>',
    '<text class="note" x="20" y="48">Static candidates only. Blank cells mean no resolved relation; they do not establish independence.</text>',
    matrixPanel(ownership, features, 'Static ownership candidates', summary.foreign_field_mutations + ' resolved foreign candidates · final amber column = unresolved', 20, 58, pitch, left, [...features, 'Unresolved'], (row, column) => row !== column && column < features.length, (_, column) => column === features.length),
    matrixPanel(snapshot.dependency_matrix, features, 'Source dependencies', summary.declared_cross_feature_references + ' declared references · ' + summary.private_cross_feature_references + ' private references', 20 + panelWidth, 58, pitch, left),
    '<text class="note" x="20" y="' + (height - 16) + '">' + summary.owned_field_mutations + ' owned candidates · ' + summary.unresolved_field_mutations + ' unresolved · ' + features.length + ' features · ' + summary.files + ' files. Reviewed runtime and external dependencies are reported separately.</text>',
  ];
  return svg(width, height, 'Source ownership and dependencies', text.join('\n'));
}

export function substitutionSvg(report) {
  const features = report.feature_names;
  const pitch = 17, left = 165, offset = 520, width = 1240, height = 190 + features.length * pitch;
  const declared = report.declared_coupling;
  const unexpected = (row, column) => row !== column && !declared.some(edge => edge.requirement === report.requirements[row] && edge.parameter === report.parameters[column]);
  const text = [
    '<text class="title" x="20" y="30">Feature substitution coverage</text>',
    '<text class="note" x="20" y="50">Each cell refers only to the specified fixture and observed contract. A finite witness does not establish independence for a whole feature family.</text>',
    matrixPanel(report.observation_matrix, report.requirements, 'Parameter matrix: authoritative', 'Change = filled; measured unchanged = white', 20, 63, 24, left, report.parameters, unexpected),
    '<text class="note" x="20" y="455">Blue off-diagonal cell: service parameter changes its declared consumer.</text>',
    '<text class="note" x="20" y="477">Equal-contract memory-to-local provider substitution is a separate witness.</text>',
    '<text class="note" x="20" y="499">Its independently seeded fixtures do not test data migration.</text>',
    matrixPanel(report.feature_matrix, features, 'Family rollup: measured or unverified', 'Filled = change · white = unchanged · gray ? = unverified', offset, 63, pitch, left),
    '<text class="note" x="20" y="' + (height - 35) + '">Rows: observed feature contracts. Columns: independently substituted feature parameters.</text>',
    '<text class="note" x="20" y="' + (height - 16) + '">The family rollup takes the maximum over measured contracts; it cannot display the service-to-consumer effect inside one family.</text>',
  ];
  return svg(width, height, 'Measured feature substitutions with explicit unknown cells', text.join('\n'));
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
