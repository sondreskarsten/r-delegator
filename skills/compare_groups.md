# Skill: compare_groups

When the user wants to compare a metric across groups — "how does X
differ by Y", "is Z higher in group A or B", "compare these segments" —
run this checklist.

## Steps

1. Confirm columns:
   ```
   inspect_var("<df_name>")
   ```

2. Check group sizes:
   ```
   run_code("count(<df_name>, <group_col>, sort = TRUE)")
   ```
   Flag tiny groups in synthesis (n < 30 risks unstable estimates).

3. Summary by group:
   ```
   run_code("<df_name> |> group_by(<group_col>) |> summarise(
     n = n(),
     mean = mean(<metric>, na.rm = TRUE),
     median = median(<metric>, na.rm = TRUE),
     sd = sd(<metric>, na.rm = TRUE),
     q25 = quantile(<metric>, 0.25, na.rm = TRUE),
     q75 = quantile(<metric>, 0.75, na.rm = TRUE)
   ) |> arrange(desc(mean))")
   ```

4. Visualize. Choose based on data shape:
   - 2-5 groups: boxplot or violin
   - 5-20 groups: ordered point + range
   - > 20 groups: histogram facets, or aggregate further
   ```
   run_code("p_cmp <- <df_name> |> ggplot(aes(<group_col>, <metric>)) +
              geom_boxplot() + coord_flip()")
   save_artifact("p_cmp", kind = "plot", name = "group_comparison",
                 description = "Boxplot of metric across groups")
   ```

5. If the user asked "is the difference significant" explicitly, run an
   appropriate test:
   - 2 groups, continuous: `t.test()` or `wilcox.test()` if non-normal
   - >2 groups, continuous: `aov()` with `TukeyHSD()` for pairwise
   - 2 groups, binary: `prop.test()` or `fisher.test()` if cell counts low
   ```
   run_code("t.test(<metric> ~ <group_col>, data = <df_name>)")
   ```

## Synthesis structure

- Lead with which group has the highest / lowest mean and by how much.
- Quote the headline number with units (e.g., "the median in 2024 was
  1.8M NOK, up from 1.5M NOK in 2023, a 20% increase").
- Note group size imbalance if it affects interpretation.
- Mention the visualization URL.
- If you ran a test, report it cleanly: "p < 0.001 (Welch t-test)".
- Don't claim significance without a test. Don't run tests the user
  didn't ask for unless the difference is borderline.
