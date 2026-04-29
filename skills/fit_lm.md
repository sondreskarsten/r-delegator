# Skill: fit_lm

When the user wants a linear model — "regress Y on X", "fit a model
predicting Y from X1, X2", "what predicts Y" — run this checklist.

## Steps

1. Confirm the dataframe and columns exist:
   ```
   inspect_var("<df_name>")
   ```

2. Check for missingness in the response and predictors:
   ```
   run_code("<df_name> |> select(<y>, <x1>, <x2>) |> summary()")
   ```
   Decide na handling (drop or impute). Note in synthesis.

3. Fit:
   ```
   run_code("m <- lm(<y> ~ <x1> + <x2>, data = <df_name>)")
   ```

4. Coefficients and significance:
   ```
   run_code("broom::tidy(m, conf.int = TRUE)")
   ```

5. Fit quality:
   ```
   run_code("broom::glance(m)")
   ```

6. Diagnostic plot:
   ```
   run_code("p_diag <- ggfortify::autoplot(m)")
   save_artifact("p_diag", kind = "plot", name = "lm_diagnostics",
                 description = "LM diagnostic plots (residuals, QQ, leverage)")
   ```
   (Fall back to `par(mfrow=c(2,2)); plot(m)` if ggfortify not present.)

7. If the data has > 1000 rows, also check influence:
   ```
   run_code("car::influencePlot(m)")
   ```

## Synthesis structure

- Lead with the headline coefficient (most important predictor, its
  estimate, CI, p-value).
- Report R² (and adjusted R²) and residual SE.
- Flag any worrying diagnostics: heteroscedasticity, non-normal
  residuals, high-leverage points.
- Mention the diagnostic plot URL.
- If multiple models could be reasonable (different predictor sets),
  note one obvious alternative the user might want to try.
