# Skill: missingness_audit

When the user asks about NAs, missing values, "where's data missing",
"what columns are incomplete", run this.

## Steps

1. Per-column missingness:
   ```
   run_code("<df_name> |>
              summarise(across(everything(), ~ sum(is.na(.)) / n())) |>
              tidyr::pivot_longer(everything(),
                                  names_to = 'column', values_to = 'pct_na') |>
              arrange(desc(pct_na))")
   ```

2. Per-row missingness distribution:
   ```
   run_code("<df_name> |>
              mutate(n_missing = rowSums(is.na(across(everything())))) |>
              count(n_missing, sort = TRUE)")
   ```

3. Co-missingness — do certain columns go missing together?
   ```
   run_code("<df_name> |>
              mutate(across(everything(), is.na)) |>
              cor(use = 'pairwise.complete.obs') |> round(2)")
   ```
   (Skip if too many columns; pick the top 10 by missingness.)

4. Time pattern, if a date column exists:
   ```
   run_code("<df_name> |>
              mutate(year = lubridate::year(<date_col>)) |>
              group_by(year) |>
              summarise(across(<key_col>, ~ sum(is.na(.)) / n())) |>
              arrange(year)")
   ```
   This often reveals "this column wasn't collected before YYYY".

5. Missingness heatmap if naniar is available:
   ```
   run_code("p_miss <- naniar::vis_miss(<df_name> |> sample_n(min(5000, n())))")
   save_artifact("p_miss", kind = "plot", name = "missingness_heatmap",
                 description = "Missingness heatmap across columns")
   ```

## Synthesis structure

- Lead: top 3 columns by % missing.
- Pattern: is missingness random, structural, or temporal?
- For each top-missing column, hypothesize one cause if possible
  ("naceCode missing pre-2010 — likely a coding scheme change")
  but mark hypotheses as such.
- Recommend: drop / impute / leave alone for each, briefly.
- Mention the heatmap URL if saved.
