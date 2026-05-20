#!/bin/bash
#SBATCH -J masif_cmp
#SBATCH -p low_gpu
#SBATCH -c 8
#SBATCH -N 1
#SBATCH --gres=gpu:1
#SBATCH --output=log.%j.out
#SBATCH --error=log.%j.err

set -euo pipefail

COMPUTE_NODE=$(hostname)
echo "Compute node: $COMPUTE_NODE"
echo "HOME: $HOME"

module load cuda/12.4
echo "CUDA Version:"
nvidia-smi || true

module load singularity/4.0.0 || true
singularity --version || true
module load squashfs-tools/4.6.1 || true

# Host paths
REPO=/cluster/home/gaohua/masif
SIF=$REPO/masif.sif
JOBDIR=$REPO/TasR
OUTDIR=$JOBDIR/results
WT_FILE=$JOBDIR/par_complex.pdb
MUT_FILE=$JOBDIR/10319_complex.pdb

# Persist MaSIF intermediate files on the host.
# This directory is mounted to /masif/data/masif_site/data_preparation in the container.
HOST_MASIF_DATA=$JOBDIR/masif_site_data

mkdir -p "$OUTDIR"
mkdir -p "$HOST_MASIF_DATA"

echo "REPO: $REPO"
echo "SIF: $SIF"
echo "JOBDIR: $JOBDIR"
echo "OUTDIR: $OUTDIR"
echo "HOST_MASIF_DATA: $HOST_MASIF_DATA"

realpath "$SIF" || true
realpath "$JOBDIR" || true

if [[ ! -f "$SIF" ]]; then
  echo "Missing SIF: $SIF" >&2
  exit 1
fi

if [[ ! -f "$WT_FILE" ]]; then
  echo "Missing WT structure: $WT_FILE" >&2
  exit 1
fi

if [[ ! -f "$MUT_FILE" ]]; then
  echo "Missing mutant structure: $MUT_FILE" >&2
  exit 1
fi

if [[ ! -f "$REPO/source/analysis/run_masif_feature_workflow.py" ]]; then
  echo "Missing workflow script: $REPO/source/analysis/run_masif_feature_workflow.py" >&2
  exit 1
fi

if [[ ! -f "$REPO/source/analysis/compare_masif_features.py" ]]; then
  echo "Missing comparison script: $REPO/source/analysis/compare_masif_features.py" >&2
  exit 1
fi

# Preflight: verify bind mounts are visible and writable inside the container.
singularity exec --nv \
  -B "$REPO:/repo" \
  -B "$JOBDIR:/work" \
  -B "$HOST_MASIF_DATA:/masif/data/masif_site/data_preparation" \
  "$SIF" \
  bash -lc '
    set -euo pipefail
    echo "[inside container] pwd=$(pwd)"
    echo "[inside container] /repo"
    ls -lah /repo | sed -n "1,12p"
    echo "[inside container] /work"
    ls -lah /work | sed -n "1,20p"
    touch /work/.bind_write_test
    rm -f /work/.bind_write_test
    mkdir -p /masif/data/masif_site/data_preparation/00-raw_pdbs
    mkdir -p /masif/data/masif_site/data_preparation/01-benchmark_surfaces
    mkdir -p /masif/data/masif_site/data_preparation/01-benchmark_pdbs
    mkdir -p /masif/data/masif_site/data_preparation/04a-precomputation_9A/precomputation
    echo "[inside container] data_preparation bind is ready"
  '

# Main run.
# This SIF was built directly from the DockerHub MaSIF image, so use
# singularity exec and explicitly call the workflow script from the bound repo.
singularity exec --nv \
  -B "$REPO:/repo" \
  -B "$JOBDIR:/work" \
  -B "$HOST_MASIF_DATA:/masif/data/masif_site/data_preparation" \
  "$SIF" \
  python /repo/source/analysis/run_masif_feature_workflow.py \
  prepare-and-compare \
  --wt-id WT_A \
  --wt-pdb /work/$(basename "$WT_FILE") \
  --mut-id MUT_A \
  --mut-pdb /work/$(basename "$MUT_FILE") \
  --compare-script /repo/source/analysis/compare_masif_features.py \
  --wt-residue A:172 \
  --mut-residue A:172 \
  --local-radius 6.0 \
  --out-dir /work/results

echo "Done."
echo "Results:"
echo "  $OUTDIR/comparison_summary.csv"
echo "  $OUTDIR/report.md"
echo "  $OUTDIR/plots/"
echo "  $OUTDIR/surfaces/"
echo "Intermediates:"
echo "  $HOST_MASIF_DATA/"
