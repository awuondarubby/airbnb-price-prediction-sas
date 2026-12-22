/* DSCI-519 Advanced Business Analytics Modeling | Fort Worth Airbnb Price Prediction | Awuonda Rubby
   Data: Inside Airbnb listings.csv (Fort Worth, TX). Target: price.

   Where each part of the brief is answered:
     Import ......................... section 1
     Price: missing, outliers, skew . section 2
     Predictors: categories, missing,
       multicollinearity, plots ..... sections 3, 4, 6, 7
     80/20 split .................... section 5
     LASSO and its assumptions ...... sections 9, 10
     Decision tree (HPSPLIT) ........ section 11
     Random forest (HPFOREST) ....... section 12
     Model comparison ............... sections 8, 13                    */

/* options mprint; */   /* switch on only when debugging macros */
ods graphics on;
options validvarname=v7;

/* 0. Project settings */
%let path = /path/to/Airbnb_FortWorth_Project; /* Set to your SAS compute environment project folder. */
%let seed    = 12345;    /* one seed for split, CV, tree and forest */
%let cutoff  = 1000;     /* prices above this are removed (section 2) */
%let mincap  = 30;       /* minimum_nights is capped here (section 4) */

/* Imputed with the training median (counts) or mean (scores) */
%let medvars  = bedrooms beds baths minimum_nights;
%let meanvars = review_scores_rating review_scores_accuracy
                review_scores_cleanliness review_scores_checkin
                review_scores_communication review_scores_location
                review_scores_value;

/* All candidate numeric predictors, used for the first VIF check */
%let numall = accommodates bedrooms beds baths minimum_nights
              availability_30 availability_60 availability_90 availability_365
              number_of_reviews number_of_reviews_ltm number_of_reviews_l30d
              reviews_per_month
              review_scores_rating review_scores_accuracy review_scores_cleanliness
              review_scores_checkin review_scores_communication
              review_scores_location review_scores_value;

/* Numeric predictors kept after the multicollinearity check (section 7) */
%let keepvars = accommodates bedrooms beds baths minimum_nights
                availability_30 availability_365
                number_of_reviews number_of_reviews_l30d reviews_per_month
                review_scores_rating review_scores_location;

/* Binary flags and collapsed categorical predictors (section 4) */
%let binvars   = no_rating shared_bath;
%let classvars = prop_grp room_grp district;

/* Squared terms built in section 5, tested in section 10 */
%let polyvars = accommodates_sq bedrooms_sq baths_sq minimum_nights_sq;

/* The 29 columns of listings.csv used in this analysis */
%let keepcols = id neighbourhood_cleansed latitude longitude property_type
                room_type accommodates bathrooms_text bedrooms beds price
                minimum_nights maximum_nights has_availability
                availability_30 availability_60 availability_90 availability_365
                number_of_reviews number_of_reviews_ltm number_of_reviews_l30d
                review_scores_rating review_scores_accuracy
                review_scores_cleanliness review_scores_checkin
                review_scores_communication review_scores_location
                review_scores_value reviews_per_month;

/* 1. Import and validate Airbnb data
   Quoted text fields in listings.csv contain line breaks, so a direct
   import returns 3,921 rows and 120 variables instead of 2,431 and 90.
   The DATA step below replaces any line break inside quotes with a space. */

filename rawcsv   "&path/listings.csv";
filename cleancsv "&path/listings_clean.csv";

data _null_;
    length ch $1;
    retain inquote 0;
    infile rawcsv recfm=n;
    file cleancsv recfm=n;
    input ch $char1.;
    if ch = '"' then inquote = not inquote;
    else if inquote and ch in ('0A'x, '0D'x) then ch = ' ';
    put ch $char1.;
run;

filename fwcsv "&path/listings_clean.csv";

proc import datafile=fwcsv out=work.fw_full dbms=csv replace;
    getnames=yes;
    guessingrows=max;
run;

data work.fw_raw;
    set work.fw_full(keep=&keepcols);
run;

title "Cleaned import: analysis columns";
proc contents data=work.fw_raw varnum;
run;

/* Evidence only: the uncleaned file imported directly */
proc import datafile=rawcsv out=work.fw_broken dbms=csv replace;
    getnames=yes;
    guessingrows=max;
run;

title "Original file imported without cleaning (for comparison only)";
proc contents data=work.fw_broken varnum;
run;
title;

/* 2. Clean and transform price
   Missing prices are deleted (the target cannot be imputed). The $1,000
   cutoff removes 17 listings; 99th percentile is $910, $750 would remove 38.
   ln(price) gives the lowest skewness of the four transformations tried. */

data work.fw1;
    set work.fw_raw;
    price_n = input(compress(price, '$,'), best12.);
run;

title "Price before cleaning";
proc univariate data=work.fw1;
    var price_n;
    histogram price_n / normal;
run;

title "Price outlier cutoff alternatives";
proc sql;
    select count(*)                as Total_Listings,
           sum(missing(price_n))   as Missing_Prices,
           sum(price_n > 750)      as Above_750,
           sum(price_n > 1000)     as Above_1000,
           sum(price_n > 1500)     as Above_1500
    from work.fw1;
quit;

data work.fw2;
    set work.fw1;
    if missing(price_n) or price_n <= 0 then delete;
    if price_n > &cutoff then delete;
    sqrt_price  = sqrt(price_n);
    ln_price    = log(price_n);
    log10_price = log10(price_n);
    inv_price   = 1 / price_n;
run;

title "Skewness of price and candidate transformations";
proc means data=work.fw2 n mean skewness kurtosis maxdec=3;
    var price_n sqrt_price ln_price log10_price inv_price;
run;

title "Price and log price after cleaning";
proc univariate data=work.fw2;
    var price_n ln_price;
    histogram price_n ln_price / normal;
run;
title;

/* 3. Explore predictors and missing values (before any changes) */
%let dsn     = work.fw2;
%let catvars = neighbourhood_cleansed property_type room_type
               has_availability bathrooms_text;

proc sql noprint;
    select count(*) into :nobs trimmed from &dsn;
quit;
%put NOTE: &nobs listings available for modeling.;

title "Categorical predictors: &nobs listings";
proc freq data=&dsn;
    tables &catvars / missing;
run;

title "Numeric predictors: counts and missing values";
proc means data=&dsn n nmiss mean median min max;
    var accommodates bedrooms beds minimum_nights maximum_nights
        availability_30 availability_60 availability_90 availability_365
        number_of_reviews number_of_reviews_ltm number_of_reviews_l30d
        reviews_per_month
        review_scores_rating review_scores_accuracy review_scores_cleanliness
        review_scores_checkin review_scores_communication
        review_scores_location review_scores_value;
run;
title;

/* 4. Prepare modeling variables
   Rule-based steps that use no other rows, so they are safe before the split. */
data work.fw3;
    set work.fw2;
    length prop_grp $14 room_grp $14 district $14;

    txt = lowcase(bathrooms_text);
    if missing(txt) then baths = .;
    else if index(txt, 'half') then baths = 0.5;
    else baths = input(scan(txt, 1, ' '), best12.);
    shared_bath = (index(txt, 'shared') > 0);

    select;
        when (property_type = 'Entire home')          prop_grp = 'EntireHome';
        when (property_type = 'Entire rental unit')   prop_grp = 'EntireUnit';
        when (property_type = 'Private room in home') prop_grp = 'PrivRoomHome';
        when (property_type in ('Room in hotel','Room in boutique hotel'))
                                                      prop_grp = 'HotelRoom';
        when (index(property_type,'Private room')=1 or
              index(property_type,'Shared room')=1)   prop_grp = 'OtherRoom';
        otherwise                                     prop_grp = 'OtherEntire';
    end;

    if room_type in ('Private room','Shared room') then room_grp = 'PrivateRoom';
    else if room_type = 'Hotel room' then room_grp = 'HotelRoom';
    else room_grp = 'EntireHome';

    if missing(neighbourhood_cleansed) then district = 'Outside';
    else if neighbourhood_cleansed in ('District 2','District 7','District 9')
         then district = compress(neighbourhood_cleansed, ' ');
    else district = 'OtherDist';

    if minimum_nights > &mincap then minimum_nights = &mincap;

    no_rating = missing(review_scores_rating);
    if missing(reviews_per_month) then reviews_per_month = 0;

    drop txt;
run;

title "Collapsed predictor categories";
proc freq data=work.fw3;
    tables prop_grp room_grp district no_rating shared_bath;
run;
title;

/* 5. Split data and impute missing values
   80/20 split first. Medians and means come from TRAINING rows only and are
   applied to both samples, so the test set never influences the fill values. */

proc surveyselect data=work.fw3 out=work.fw_split
                  samprate=0.8 seed=&seed outall method=srs;
run;

proc means data=work.fw_split(where=(selected=1)) noprint;
    var &medvars &meanvars;
    output out=work.impute_stats
        median(bedrooms beds baths minimum_nights)=
            med_bedrooms med_beds med_baths med_minimum_nights
        mean(review_scores_rating review_scores_accuracy
             review_scores_cleanliness review_scores_checkin
             review_scores_communication review_scores_location
             review_scores_value)=
            avg_rating avg_accuracy avg_cleanliness avg_checkin
            avg_communication avg_location avg_value;
run;

data work.train work.test;
    if _n_ = 1 then set work.impute_stats(keep=
        med_bedrooms med_beds med_baths med_minimum_nights
        avg_rating avg_accuracy avg_cleanliness avg_checkin
        avg_communication avg_location avg_value);
    set work.fw_split;

    array med_x[4]    bedrooms beds baths minimum_nights;
    array med_fill[4] med_bedrooms med_beds med_baths med_minimum_nights;

    array mean_x[7]   review_scores_rating review_scores_accuracy
                      review_scores_cleanliness review_scores_checkin
                      review_scores_communication
                      review_scores_location review_scores_value;
    array mean_fill[7] avg_rating avg_accuracy avg_cleanliness
                      avg_checkin avg_communication avg_location avg_value;

    do _j = 1 to dim(med_x);
        if missing(med_x[_j]) then med_x[_j] = med_fill[_j];
    end;
    do _j = 1 to dim(mean_x);
        if missing(mean_x[_j]) then mean_x[_j] = mean_fill[_j];
    end;

    accommodates_sq   = accommodates**2;
    bedrooms_sq       = bedrooms**2;
    baths_sq          = baths**2;
    minimum_nights_sq = minimum_nights**2;

    if selected = 1 then output work.train;
    else output work.test;

    drop selected _j med_: avg_:;
run;

proc sql noprint;
    select count(*) into :ntrain trimmed from work.train;
    select count(*) into :ntest  trimmed from work.test;
quit;
%put NOTE: Training = &ntrain observations.;
%put NOTE: Testing = &ntest observations.;

title "Training sample: missing values after imputation";
proc means data=work.train n nmiss;
    var &medvars &meanvars reviews_per_month;
run;

title "Test sample: missing values after imputation";
proc means data=work.test n nmiss;
    var &medvars &meanvars reviews_per_month;
run;
title;

/* 6. Explore predictor relationships (training data only) */

%macro scatters(vars=);
    %local i v;
    %do i = 1 %to %sysfunc(countw(&vars));
        %let v = %scan(&vars, &i);
        title "ln_price versus &v";
        proc sgplot data=work.train;
            scatter x=&v y=ln_price / markerattrs=(size=4) transparency=0.7;
            loess x=&v y=ln_price / nomarkers lineattrs=(thickness=3);
        run;
    %end;
    title;
%mend scatters;

%scatters(vars=accommodates bedrooms baths minimum_nights beds reviews_per_month)

%macro boxes(vars=);
    %local i v;
    %do i = 1 %to %sysfunc(countw(&vars));
        %let v = %scan(&vars, &i);
        title "ln_price by &v";
        proc sgplot data=work.train;
            vbox ln_price / category=&v;
        run;
    %end;
    title;
%mend boxes;

%boxes(vars=prop_grp room_grp district shared_bath no_rating)

/* 7. Check multicollinearity
   Full VIF and correlations guided the drop list; reduced VIF confirms it. */
title "VIF: all candidate numeric predictors";
proc reg data=work.train plots=none;
    model ln_price = &numall / vif;
run;
quit;

title "Correlations: availability windows";
proc corr data=work.train nosimple;
    var availability_30 availability_60 availability_90 availability_365;
run;

title "Correlations: review scores";
proc corr data=work.train nosimple;
    var review_scores_rating review_scores_accuracy review_scores_cleanliness
        review_scores_checkin review_scores_communication
        review_scores_location review_scores_value;
run;

title "VIF: reduced predictor set";
proc reg data=work.train plots=none;
    model ln_price = &keepvars / vif;
run;
quit;
title;

/* 8. Create RMSE evaluation macro
   Reports RMSE on the log scale and in dollars (exp of prediction, no bias correction). */
proc sql;
    create table work.rmse_results
        (model char(20), sample char(8), n num,
         rmse_log num format=8.4, rmse_dollar num format=dollar8.2);
quit;

%macro rmse(data=, pred=, model=, sample=);
    proc sql;
        insert into work.rmse_results
        select "&model", "&sample", count(*),
               sqrt(mean((ln_price - &pred)**2)),
               sqrt(mean((price_n - exp(&pred))**2))
        from &data
        where &pred is not null;
    quit;
%mend rmse;

/* 9. LASSO regression
   Ten-fold cross-validation selects the model.
   CLASS variables are treated as categorical effects. */

proc glmselect data=work.train seed=&seed plots=(coefficientpanel criterionpanel);
    class &classvars;
    model ln_price = &keepvars &binvars &classvars /
          selection=lasso(choose=cv stop=none)
          cvmethod=random(10)
          stats=(adjrsq aic sbc);
    output out=work.train_lasso predicted=p_lasso residual=r_lasso;
    score data=work.test out=work.test_lasso predicted=p_lasso residual=r_lasso;
run;

%rmse(data=work.train_lasso, pred=p_lasso, model=LASSO, sample=Train)
%rmse(data=work.test_lasso,  pred=p_lasso, model=LASSO, sample=Test)

title "Residuals vs predicted (training)";
proc sgplot data=work.train_lasso;
    scatter x=p_lasso y=r_lasso / markerattrs=(size=4);
    refline 0 / axis=y;
run;

title "Residual distribution (training)";
proc univariate data=work.train_lasso noprint;
    var r_lasso;
    histogram r_lasso / normal;
    qqplot r_lasso / normal(mu=est sigma=est);
run;
title;

/* 10. LASSO with squared terms (curvature seen in section 6 plots) */
proc glmselect data=work.train seed=&seed;
    class &classvars;
    model ln_price = &keepvars &polyvars &binvars &classvars /
          selection=lasso(choose=cv stop=none)
          cvmethod=random(10)
          stats=(adjrsq aic sbc);
    output out=work.train_lassop predicted=p_lassop residual=r_lassop;
    score data=work.test out=work.test_lassop predicted=p_lassop residual=r_lassop;
run;

%rmse(data=work.train_lassop, pred=p_lassop, model=LASSO_poly, sample=Train)
%rmse(data=work.test_lassop,  pred=p_lassop, model=LASSO_poly, sample=Test)

/* 11. Decision tree
   Grown on training data, pruned by cost complexity, scored on test through saved code. */

filename treecode "&path/tree_score.sas";

proc hpsplit data=work.train seed=&seed leafsize=10;
    class &classvars;
    model ln_price = &keepvars &binvars &classvars;
    grow variance;
    prune costcomplexity;
    code file=treecode;
run;

data work.train_tree;
    set work.train;
    %include treecode;
    p_tree = P_ln_price;
run;

data work.test_tree;
    set work.test;
    %include treecode;
    p_tree = P_ln_price;
run;

%rmse(data=work.train_tree, pred=p_tree, model=Tree, sample=Train)
%rmse(data=work.test_tree,  pred=p_tree, model=Tree, sample=Test)

/* 12. Random forest
   Model is saved, then HP4SCORE scores train and test from the saved file. */

filename rfmodel "&path/rf_model.bin";

proc hpforest data=work.train maxtrees=300 vars_to_try=6 leafsize=5 seed=&seed;
    target ln_price / level=interval;
    input &keepvars &binvars / level=interval;
    input &classvars / level=nominal;
    ods output fitstatistics=work.rf_fit variableimportance=work.rf_vi;
    save file=rfmodel;
run;

proc hp4score data=work.train;
    id ln_price price_n;
    score file=rfmodel out=work.train_rf;
run;

proc hp4score data=work.test;
    id ln_price price_n;
    score file=rfmodel out=work.test_rf;
run;

data work.train_rf;
    set work.train_rf;
    p_rf = P_ln_price;
run;

data work.test_rf;
    set work.test_rf;
    p_rf = P_ln_price;
run;

%rmse(data=work.train_rf, pred=p_rf, model=Forest, sample=Train)
%rmse(data=work.test_rf,  pred=p_rf, model=Forest, sample=Test)

/* 13. Compare model performance (test RMSE decides) */
title "RMSE: all models";
proc print data=work.rmse_results noobs;
run;

title "Random forest: variable importance";
proc print data=work.rf_vi noobs;
run;
title;