# Benchmarks

Source [7f5a1058b1ee](https://github.com/D3MZ/Cordis.jl/commit/7f5a1058b1eee732e9192d4568c53174f9cd5ccf) · [upstream Cordis 4.0.0-rc.14](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c) · 6/6 matching observations · [Raw results](benchmark/results/latest.json)

1.13.4 / Node v24.22.3 · INTEL(R) XEON(R) PLATINUM 8573C · one execution thread · GC enabled.

<table>
<thead>
<tr><th rowspan="2">ID</th><th rowspan="2">Measured operation</th><th rowspan="2">Speedup</th><th colspan="3">Cordis.jl</th><th>Cordis</th></tr>
<tr><th>Median (ms)</th><th>Bytes</th><th>Allocs</th><th>Median (ms)</th></tr>
</thead>
<tbody>
<tr><td>C01</td><td>Single component activation and disposal</td><td align="right">1793×</td><td align="right">0.000186</td><td align="right">272</td><td align="right">5</td><td align="right">0.3335</td></tr>
<tr><td>C02</td><td>Two independent instances; selective removal</td><td align="right">221.5×</td><td align="right">0.001728</td><td align="right">2,368</td><td align="right">36</td><td align="right">0.3828</td></tr>
<tr><td>C03</td><td>Missing dependency; activation on provision and withdrawal</td><td align="right">203.5×</td><td align="right">0.001807</td><td align="right">2,240</td><td align="right">39</td><td align="right">0.3678</td></tr>
<tr><td>C04</td><td>Required service; consumer cleanup before provider cleanup</td><td align="right">264.1×</td><td align="right">0.001805</td><td align="right">3,264</td><td align="right">34</td><td align="right">0.4765</td></tr>
<tr><td>C05</td><td>Equal-valued provider replacement; consumer restart</td><td align="right">145.6×</td><td align="right">0.002966</td><td align="right">3,312</td><td align="right">54</td><td align="right">0.4318</td></tr>
<tr><td>C06</td><td>Two effects; reverse-ordered cleanup</td><td align="right">1253×</td><td align="right">0.000269</td><td align="right">496</td><td align="right">12</td><td align="right">0.3371</td></tr>
</tbody>
</table>

Matched observable lifecycle paths; explicit Julia reconciliation versus native Cordis fibers. Speedup is computed from unrounded medians; — denotes an inconclusive family-wise 95% median-ratio interval under the sampling model.
