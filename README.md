# Benchmarks

[Upstream Cordis 4.0.0-rc.14](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c) · [Benchmark runs](https://github.com/D3MZ/Cordis.jl/actions/workflows/benchmarks.yml)

<table>
<thead>
<tr><th rowspan="2">ID</th><th rowspan="2">Measured operation</th><th rowspan="2">Speedup</th><th colspan="3">Cordis.jl</th><th>Cordis</th></tr>
<tr><th>Median (ms)</th><th>Bytes</th><th>Allocs</th><th>Median (ms)</th></tr>
</thead>
<tbody>
<tr><td>C01</td><td>Single component activation and disposal</td><td align="right">—</td><td align="right">—</td><td align="right">—</td><td align="right">—</td><td align="right">—</td></tr>
<tr><td>C02</td><td>Two independent instances; selective removal</td><td align="right">—</td><td align="right">—</td><td align="right">—</td><td align="right">—</td><td align="right">—</td></tr>
<tr><td>C03</td><td>Missing dependency; activation on provision and withdrawal</td><td align="right">—</td><td align="right">—</td><td align="right">—</td><td align="right">—</td><td align="right">—</td></tr>
<tr><td>C04</td><td>Required service; consumer cleanup before provider cleanup</td><td align="right">—</td><td align="right">—</td><td align="right">—</td><td align="right">—</td><td align="right">—</td></tr>
<tr><td>C05</td><td>Equal-valued provider replacement; consumer restart</td><td align="right">—</td><td align="right">—</td><td align="right">—</td><td align="right">—</td><td align="right">—</td></tr>
<tr><td>C06</td><td>Two effects; reverse-ordered cleanup</td><td align="right">—</td><td align="right">—</td><td align="right">—</td><td align="right">—</td><td align="right">—</td></tr>
</tbody>
</table>

Measurements pending first successful benchmark run.
