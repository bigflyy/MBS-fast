#!/bin/bash
# Same fullauto command on the work double-single build, without and with the
# forced orientation pipeline (CPU tracing overlapped with GPU diffraction).
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MBS_E2E_TAG=plain bash "$here/e2e_fullauto.sh" col5_e05 work:gpu/bin/mbs_po_gpu_float_ds
MBS_E2E_TAG=pipe MBS_E2E_EXTRA=--orientation-pipeline bash "$here/e2e_fullauto.sh" col5_e05 work:gpu/bin/mbs_po_gpu_float_ds
