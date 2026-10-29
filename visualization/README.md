# PsychiBench manuscript visualizations

This directory contains the scripts used to generate manuscript Figures 2--5,
Supplementary Figures S1--S16 and the WideSearch contextualization figure.
By default, figures omit panel titles and subtitles, while retaining captions,
axis titles, panel letters, tick labels, facet categories and legends.
Set `HISLE_HIDE_INTERNAL_TITLES=0` to include panel titles and subtitles again.
Single-panel wrappers, historical ICC calibration searches, historical figures
and previously rendered images are intentionally excluded.

All scripts read the frozen inputs in `../data_analysis/data_prepare/` and write
new products only beneath `artifacts/`. Figure bundles contain PDF, SVG,
600-dpi TIFF and 300-dpi PNG files together with source-data tables, fitted
models, audit files and provenance manifests.

Install the statistical and figure-rendering dependencies with:

```bash
Rscript visualization/requirements.R
```

Run the complete figure pipeline from the repository root:

```bash
Rscript visualization/run_all.R
```

The execution order is fixed because Supplementary Figure S15 consumes the
sequential pair mapping produced for S14 and an attachment-modality mapping
derived from `datasets/attachment/`.

Key entry points:

- `make_nature_figures_full_real.R`: main Figures 2--4.
- `make_fig5_variants_measurement.R`: main Figure 5 with held-out human
  validation.
- `supplementary/make_s01_s06_figures.R`: S1--S6.
- `supplementary/make_s07_s13_s15_figures.R`: S7--S13 and S15.
- `supplementary/make_s14_leave_one_pair_out.R`: S14.
- `supplementary/make_s16_human_validation.R`: S16.
- `supplementary/make_widesearch_transfer_figure.R`: WideSearch results.
