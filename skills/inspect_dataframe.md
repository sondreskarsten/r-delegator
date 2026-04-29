# Skill: inspect_dataframe

When the user wants you to "look at" / "give me an EDA on" / "tell me
about" a dataframe, run this checklist.

## Steps

1. Verify the object exists and is tabular:
   ```
   inspect_var("<name>")
   ```

2. Dimensions and column types are now visible. If anything looks
   surprising (mixed types, list columns, factors), call out in
   synthesis.

3. Missingness audit:
   ```
   run_code("colSums(is.na(<name>)) |> sort(decreasing = TRUE) |> head(10)")
   ```
   Report columns with > 5% missing in synthesis.

4. For each numeric column with low missingness, check distribution:
   ```
   run_code("summary(<name>$<col>)")
   ```
   Note skew, range, presence of zeros / negatives.

5. For each categorical column with < 30 levels:
   ```
   run_code("count(<name>, <col>, sort = TRUE) |> head(10)")
   ```

6. If a date column exists:
   ```
   run_code("range(<name>$<date_col>, na.rm = TRUE)")
   run_code("count(<name>, year = lubridate::year(<date_col>)) |> arrange(year)")
   ```

7. Save a quick visual:
   ```
   run_code("p_eda <- GGally::ggpairs(<name> |> select(where(is.numeric)) |> head(1000))")
   save_artifact("p_eda", kind = "plot", name = "<name>_pairs",
                 description = "Pairwise scatter for numeric columns")
   ```
   (Skip if `GGally` not available; substitute `pairs()` or single
   histogram of the most interesting column.)

## Synthesis structure

- Lead: object is a <n> x <p> tibble covering <date range or domain>.
- Highlight the 1-3 most notable missingness issues.
- Highlight the 1-3 most notable distributional features.
- Mention the saved plot URL.
- One open question for the orchestrator: "Want to dig into <X>?"
