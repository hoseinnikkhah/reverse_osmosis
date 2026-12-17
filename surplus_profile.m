%% surplus_profile.m
%  Where the curtailed PV energy goes, for Reviewer 1 comment 7.
%
%  For each operating strategy at its own LCOW-optimal PV size (read from
%  optimize_<tag>.mat), this script reruns ONE year of hourly dispatch with
%  exactly the same rules as Optimize_Design.m and reports:
%    - annual PV generation, energy used by the plant, surplus (curtailed)
%    - why the surplus occurs, hour by hour:
%        (a) plant OFF  : PV below the power of one train (mornings,
%                         evenings, cloudy days)
%        (b) PART LOAD  : some trains on, but the leftover PV is too small
%                         to start the next train (discrete train steps)
%        (c) FULL LOAD  : all trains on at their maximum, PV above plant
%                         capacity (midday peaks)
%    - monthly generation, use and surplus
%    - peak surplus power and the number of hours with surplus
%  It plots monthly energy, a surplus duration curve and the average daily
%  profile for a summer and a winter month.
%
%  Inputs: the same files Optimize_Design.m uses, plus optimize_<tag>.mat.
%  Runtime: a few seconds (three dispatch years, no grid search).

clear; close all; clc;

% ---- settings (keep identical to Optimize_Design.m) ---------------------
ERDFILES  = {'erd_operating_Conv_7e_96v_R35_k3.mat'};
PVFILE    = 'pv_generation.mat';
OPTFILE   = 'optimize_Conv_7e_96v_R35_k3.mat';
BASE_YEAR = 2021;
MONTH_SUMMER = 7;   MONTH_WINTER = 1;     % months for the daily profile plot
% ------------------------------------------------------------------------

%% ---- train data (as Optimize_Design.m section 2) ----------------------
tr = struct('J',[],'R',[],'Qp',[],'Pel',[],'ok',[],'isDesign',[]);
for f = 1:numel(ERDFILES)
    E = load(ERDFILES{f});
    if f == 1, E1 = E; end
    J  = double(E.Jset(:));
    nJ = numel(J);
    [~, jd] = min(abs(J - double(E.d.J_design)));
    tr.J        = [tr.J;   J];
    tr.R        = [tr.R;   repmat(double(E.d.R_set), nJ, 1)];
    tr.Qp       = [tr.Qp;  double(E.Qp_set(:))];
    tr.Pel      = [tr.Pel; double(E.Pel)];
    tr.ok       = [tr.ok;  logical(E.okSpd)];
    tr.isDesign = [tr.isDesign; (1:nJ)' == jd];
end
k = double(E1.k_trains);

%% ---- PV and day-of-year join (as Optimize_Design.m section 3) ----------
V  = load(PVFILE);  pv = V.pv;
doy_sw = day(E1.dates(:), 'dayofyear');
map = nan(365,1);
for dd = 1:365
    kk = find(doy_sw == dd, 1, 'first');
    if ~isempty(kk), map(dd) = kk; end
end
keep = year(pv.time) == BASE_YEAR;
t    = pv.time(keep);
doy  = day(t, 'dayofyear');  doy(doy == 366) = 365;
pu   = pv.p_unit(keep);
swI  = map(doy);

%% ---- strategies and their optimal PV size ------------------------------
R = load(OPTFILE);
STRAT = R.STRAT;
nS = numel(STRAT);

out = [];  M = struct();  HR = cell(1, nS);
for s = 1:nS
    sel = true(size(tr.J));
    if STRAT(s).fixedJ, sel = tr.isDesign; end
    P = R.stratTab(s, 1);                                   % kWp
    H = dispatchHourly(P, k, tr, sel, pu, swI, STRAT(s).T_on);

    % self-check against the saved optimisation result
    assert(abs(sum(H.water) - R.stratTab(s,3)) <= 1e-6 * R.stratTab(s,3), ...
           'Dispatch for "%s" does not reproduce optimize file (%.0f vs %.0f m3)', ...
           STRAT(s).name, sum(H.water), R.stratTab(s,3));

    sur  = H.gen - H.used;                                  % kW, hourly
    off  = H.mrun == 0;
    full = H.mrun == k;
    part = ~off & ~full;

    o.name     = STRAT(s).name;
    o.P        = P;
    o.gen      = sum(H.gen)  / 1e3;                         % MWh/yr
    o.used     = sum(H.used) / 1e3;                         % MWh/yr
    o.surplus  = sum(sur)    / 1e3;                         % MWh/yr
    o.sur_off  = sum(sur(off))  / 1e3;                      % MWh/yr
    o.sur_part = sum(sur(part)) / 1e3;
    o.sur_full = sum(sur(full)) / 1e3;
    o.peak_kW  = max(sur);                                  % kW
    o.hrs_sur  = nnz(sur > 1);                              % h/yr with > 1 kW surplus
    o.hrs_off_sun = nnz(off & H.gen > 1);                   % daylight hours, plant off
    out = [out o];                                         %#ok<AGROW>
    clear o

    mo = month(t(:))';
    for m = 1:12
        M.gen(s,m)  = sum(H.gen(mo == m))  / 1e3;
        M.used(s,m) = sum(H.used(mo == m)) / 1e3;
    end
    HR{s} = H;
end
M.sur = M.gen - M.used;

%% ---- print --------------------------------------------------------------
fprintf('\nPV surplus by strategy, k = %d trains, solar year %d\n', k, BASE_YEAR);
fprintf('%-34s', '');  fprintf('%15s', out.name);  fprintf('\n');
pr = @(lbl, v, fmt) fprintf(['%-34s' repmat(['%15' fmt], 1, nS) '\n'], lbl, v);
pr('PV size (kWp)',                       [out.P],        '.0f');
pr('PV generation (MWh/yr)',              [out.gen],      '.0f');
pr('Used by SWRO (MWh/yr)',               [out.used],     '.0f');
pr('Surplus, curtailed (MWh/yr)',         [out.surplus],  '.0f');
pr('  (a) plant off, PV < 1 train',       [out.sur_off],  '.0f');
pr('  (b) part load, step to next train', [out.sur_part], '.0f');
pr('  (c) full load, PV > plant',         [out.sur_full], '.0f');
pr('Peak surplus power (kW)',             [out.peak_kW],  '.0f');
pr('Hours with surplus (h/yr)',           [out.hrs_sur],  '.0f');
pr('Daylight hours, plant off (h/yr)',    [out.hrs_off_sun], '.0f');

fprintf('\nMonthly surplus (MWh), strategy "%s"\n', out(1).name);
mn = {'Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'};
fprintf('%6s', mn{:});  fprintf('\n');
fprintf('%6.0f', M.sur(1,:));  fprintf('\n');

T = struct2table(out);
writetable(T, 'pv_surplus_summary.csv');
Tm = array2table([(1:12)' M.gen' M.used' M.sur'], 'VariableNames', ...
     [{'month'}, strcat('gen_',   matlab.lang.makeValidName({out.name})), ...
                 strcat('used_',  matlab.lang.makeValidName({out.name})), ...
                 strcat('surplus_',matlab.lang.makeValidName({out.name}))]);
writetable(Tm, 'pv_surplus_monthly.csv');
fprintf('\nSaved pv_surplus_summary.csv and pv_surplus_monthly.csv\n');

%% ---- figures (base strategy = first in STRAT) ---------------------------
H = HR{1};
figure('Name','surplus 1/3 - monthly energy','Color','w','Position',[60 420 640 420]);
bar(1:12, [M.used(1,:); M.sur(1,:)]', 'stacked');
set(gca, 'XTick', 1:12, 'XTickLabel', mn);
ylabel('Energy  (MWh/month)');
legend({'used by SWRO', 'surplus (curtailed)'}, 'Location', 'northwest', 'Box', 'off');
title(sprintf('PV energy use, %s, %d kWp', out(1).name, out(1).P));

figure('Name','surplus 2/3 - duration curve','Color','w','Position',[720 420 640 420]);
hold on;
for s = 1:nS
    sr = sort(HR{s}.gen - HR{s}.used, 'descend');
    plot(1:numel(sr), sr, 'LineWidth', 1.4);
end
xlabel('Hours per year');  ylabel('Surplus PV power  (kW)');
legend({out.name}, 'Box', 'off');  grid on;  xlim([0 4500]);
title('Surplus duration curve');

figure('Name','surplus 3/3 - daily profile','Color','w','Position',[380 20 820 380]);
hh = hour(t(:))';  mo = month(t(:))';
mList = [MONTH_WINTER MONTH_SUMMER];
for j = 1:2
    subplot(1,2,j);  hold on;
    g = zeros(1,24);  u = g;
    for h0 = 0:23
        sel = (mo == mList(j)) & (hh == h0);
        g(h0+1) = mean(H.gen(sel));  u(h0+1) = mean(H.used(sel));
    end
    area(0:23, g, 'FaceColor', [1 .85 .5], 'EdgeColor', 'none');
    area(0:23, u, 'FaceColor', [.35 .55 .8], 'EdgeColor', 'none');
    xlim([0 23]);  xlabel('Hour of day (UTC)');  ylabel('Mean power  (kW)');
    title(sprintf('%s, %s', mn{mList(j)}, out(1).name));
    legend({'PV generation', 'used by SWRO'}, 'Box', 'off', 'Location', 'northwest');
end

%% ====================== LOCAL FUNCTIONS =================================
function H = dispatchHourly(P, k, tr, sel, pu, swIdx, T_on)
%  Same dispatch rules as dispatchYear in Optimize_Design.m, but returns the
%  hourly vectors instead of annual sums.
    o    = find(sel);
    nO   = numel(o);
    nH   = numel(pu);
    mVec = kron((1:k)', ones(nO,1));
    oVec = repmat(o, k, 1);
    Pn   = mVec .* tr.Pel(oVec, swIdx);         % kW, options x hours
    Pav  = P * reshape(pu, 1, nH);              % kW
    feas = tr.ok(oVec, swIdx) & (Pn <= Pav);

    if T_on > 1
        mmax = max(feas .* mVec, [], 1);
        mcap = zeros(1, nH);
        for m = 1:k
            mcap(keepLongRuns(mmax >= m, T_on)) = m;
        end
        feas = feas & (mVec <= mcap);
    end

    q     = mVec .* tr.Qp(oVec);                % m3/h per option
    score = q - 1e-6 * Pn;
    score(~feas) = -Inf;
    [best, ib] = max(score, [], 1);
    on = isfinite(best);

    H.water = zeros(1, nH);  H.used = H.water;  H.mrun = H.water;
    ii = ib(on);
    H.water(on) = reshape(q(ii), 1, []);
    H.used(on)  = reshape(Pn(sub2ind(size(Pn), ii, find(on))), 1, []);
    H.mrun(on)  = reshape(mVec(ii), 1, []);
    H.gen       = Pav;
end

function out = keepLongRuns(mask, T)
%  Clear every run of true values shorter than T.
    d  = diff([false mask false]);
    st = find(d == 1);
    en = find(d == -1) - 1;
    out = mask;
    for r = find(en - st + 1 < T)
        out(st(r):en(r)) = false;
    end
end
