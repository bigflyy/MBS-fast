#!/usr/bin/env python3
"""Per-angle differences of tests/test_gpu_reduced_profiles.py's case (absorbing
triangulated dust, coherent) between a reference and candidate binaries.
Usage: stress_rows.py ROOT REFERENCE CANDIDATE [CANDIDATE...]"""
import os, subprocess, sys, tempfile
from pathlib import Path
root = Path(sys.argv[1]); binaries = sys.argv[2:]
env = {k: v for k, v in os.environ.items() if not k.startswith(('MBS_', 'OMP_', 'GOMP_'))}
env.update(MBS_GPU_BLOCK='256', MBS_GPU_WARP_BEAMS='0')
with tempfile.TemporaryDirectory(prefix='mbs-stress-') as tmp:
    work = Path(tmp); grid = work / 'theta.csv'
    grid.write_text('0\n0.01\n19.1\n86\n101\n170\n171.675\n177.825\n177.875\n180\n')
    base = ['--method', 'po', '--backend', 'cuda', '--pf', str(root / 'tests/data/phase_dust15.dat'),
            '--rs', '500', '--ri', '1.2906', '.00042407', '--wavelength-um', '1.55', '--absorption',
            '--max-reflections', '8', '--sobol-seed', '64', '71', '--sobol-offset', '1048576',
            '--haar-alpha', '--phi-points', '8', '--theta-grid-file', str(grid),
            '--symmetry', '1', '1', '--cutoff-profile', 'off', '--threads', '2', '--close']
    matrices = []
    for i, binary in enumerate(binaries):
        dest = work / ('run%d' % i)
        run = subprocess.run([binary] + base + ['--output', str(dest)], env=env, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, universal_newlines=True, timeout=300)
        if run.returncode: print(run.stdout[-2000:]); sys.exit(1)
        matrices.append([[float(x) for x in r.split()] for r in
                         (dest / (dest.name + '.dat')).read_text().splitlines()[1:] if r.strip()])
    ref = matrices[0]
    print('theta   M11(ref)      ' + '  '.join('cand%d max|dMij|/M11 (element)' % i for i in range(1, len(binaries))))
    for k, r in enumerate(ref):
        cells = []
        for m in matrices[1:]:
            c = m[k]; err = [abs(r[j] - c[j]) / r[2] for j in range(2, 18)]
            j = max(range(16), key=lambda q: err[q])
            cells.append('%.3e (M%d%d)' % (err[j], j // 4 + 1, j % 4 + 1))
        print('%-7s %.6e  %s' % (r[0], r[2], '   '.join(cells)))
