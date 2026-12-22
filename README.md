# Airbnb Nightly Price Prediction in SAS

**Awuonda Rubby | Advanced Business Analytics Modeling, University of South Dakota | Fall 2026**

## Business problem
How accurately can listing attributes predict advertised nightly prices in Fort Worth, Texas? Compare interpretable regression and tree-based models to support pricing benchmarks and understand key price-related attributes.

## Data and approach
- **Source:** [Inside Airbnb](https://insideairbnb.com/get-the-data/), Fort Worth detailed listing data (`listings.csv` after decompressing the detailed download). The repaired import contained 2,431 listings and 90 variables.
- **Data engineering:** diagnosed malformed CSV ingestion caused by embedded line breaks in quoted fields; repaired the CSV in SAS and retained 29 candidate fields.
- **Preparation:** excluded missing target prices and values over $1,000; retained 2,150 listings. Modeled natural-log price and imputed numeric values using training-only medians/means.
- **Validation:** fixed-seed 80/20 split (1,720 training, 430 test); investigated multicollinearity and nonlinear predictor relationships.
- **Models:** LASSO regression, LASSO with squared terms, decision tree, and random forest.
- **SAS procedures:** IMPORT, SURVEYSELECT, REG, GLMSELECT, HPSPLIT, HPFOREST and HP4SCORE.

## Held-out model comparison
| Model | Test RMSE (log price) | Test RMSE (USD) |
|---|---:|---:|
| LASSO with squared terms | **0.3490** | **100.59** |
| LASSO | 0.3580 | 103.09 |
| Decision tree | 0.3756 | 100.88 |
| Random forest | 0.3545 | 102.55 |

![Held-out prediction error across four models](results.png)

The polynomial LASSO had the lowest error on both scales in this comparison. Property capacity and attributes such as bedrooms, bathrooms and minimum stay were important predictors. The more complex tree models did not materially improve dollar error on the held-out sample.

## Recommendation and limitations
Use the interpretable LASSO model as an initial pricing benchmark, not an automated pricing engine. Dollar RMSE differences were small and depend on one random split; expensive listings were excluded. Listed prices are asking prices, not realized booking revenue. Back-transformed predictions use simple exponentiation without retransformation correction. The findings are from the final academic report, rather than a new execution.

## Reproduce the analysis
1. Download the detailed listing file and decompress it to `listings.csv` in your local SAS project folder.
2. Open [price_prediction.sas](price_prediction.sas) and set the `path` macro to your SAS compute folder.
3. Run the program in a SAS environment with the required high-performance modeling procedures available.

The original SAS environment-specific home path was replaced with a configurable placeholder. Raw data, model binaries and listing-level outputs are not included.
