# Skill: timeseries_check

When the user wants you to look at a time series — "trend over time",
"seasonality", "is it growing", "anything weird in the time pattern" —
run this checklist.

## Steps

1. Verify a date/time column exists and parses cleanly:
   ```
   inspect_var("<df_name>")
   run_code("class(<df_name>$<date_col>)")
   run_code("range(<df_name>$<date_col>, na.rm = TRUE)")
   ```

2. Check granularity (daily? monthly? irregular?):
   ```
   run_code("<df_name> |> arrange(<date_col>) |>
              mutate(gap = as.numeric(<date_col> - lag(<date_col>))) |>
              count(gap, sort = TRUE) |> head()")
   ```

3. Aggregate to a sensible cadence. Default to monthly:
   ```
   run_code("ts_monthly <- <df_name> |>
              mutate(month = lubridate::floor_date(<date_col>, 'month')) |>
              count(month) |>
              arrange(month)")
   ```

4. Plot trend:
   ```
   run_code("p_ts <- ts_monthly |> ggplot(aes(month, n)) +
              geom_line() + geom_point() +
              labs(x = NULL, y = '<metric>') + theme_minimal()")
   save_artifact("p_ts", kind = "plot", name = "monthly_trend",
                 description = "Monthly time series of the chosen metric")
   ```

5. Decompose if 24+ months and you suspect seasonality:
   ```
   run_code("ts_obj <- ts(ts_monthly$n,
                          start = c(year(min(ts_monthly$month)),
                                    month(min(ts_monthly$month))),
                          frequency = 12)
              p_decomp <- forecast::autoplot(decompose(ts_obj))")
   save_artifact("p_decomp", kind = "plot", name = "decomposition",
                 description = "Classical decomposition (trend/seasonal/remainder)")
   ```

6. Anomaly check (simple — values >3 SD from rolling mean):
   ```
   run_code("ts_monthly |>
              mutate(roll_mean = zoo::rollmean(n, 12, fill = NA, align='right'),
                     roll_sd   = zoo::rollapply(n, 12, sd, fill = NA, align='right'),
                     z         = (n - roll_mean) / roll_sd) |>
              filter(abs(z) > 3) |> arrange(desc(abs(z)))")
   ```

## Synthesis structure

- Lead: time range, granularity, total observations.
- Trend direction: stable / growing / declining, with magnitude.
- Seasonality: present? Period? (Note "winter peak" or "Q1 peak"
  preferred over "lag-3 peak".)
- Anomalies: list any > 3 SD outliers with dates.
- Mention monthly_trend.png URL.
