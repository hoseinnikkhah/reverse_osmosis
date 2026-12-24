clear; close all; clc;
fprintf('>>> running startup_losses.m  (Reviewer 2, comment 9)\n');
%  Part A: effect of start-up, shutdown and flushing losses on water and
%          LCOW, from the saved optimisation results (no new dispatch).
%  Part B: daily and monthly production of the optimum design (hourly
%          dispatch repeated for one design, same rule as Optimize_Design.m).

%% ====================== 1.  SETTINGS  =================================
OPTFILE  = 'optimize_Conv_7e_96v_R35_k3.mat';     % from Optimize_Design.m
ERDFILE  = 'erd_operating_Conv_7e_96v_R35_k3.mat';
PVFILE   = 'pv_generation.mat';
BASE_YEAR = 2021;
K_PLANT   = 3;                 % trains
P_DETAIL  = 4250;              % kWp, design for Part B

% Loss assumptions (low / intermediate / high) - stated in the manuscript
T_DUMP   = [5 10 15];          % min of off-spec permeate discarded per train start
N_FLUSH  = [1 2 3];            % permeate flush per train stop, in vessel volumes
D_VESSEL = 0.2032;             % m, inner diameter of an 8-inch pressure vessel
L_ELEM   = 1.016;              % m, length of one 40-inch element
% -----------------------------------------------------------------------

%% ====================== 2.  LOAD  =====================================
O = load(OPTFILE);
E = load(ERDFILE);
G = O.G;  Pg = O.P_GRID(:)';  Ks = O.K_SET(:)';
ik = find(Ks == K_PLANT, 1);
names = {O.STRAT.name};

kt     = double(E.k_trains);
nVtr   = double(E.d.n_vess) / kt;                          % vessels per train
V_ves  = pi*(D_VESSEL/2)^2 * double(E.d.n_elem) * L_ELEM;  % m3 per vessel
V_tr   = nVtr * V_ves;                                     % m3 per train
Qp_min = double(E.Qp_set(1));                              % m3/h per train at lowest flux

fprintf('vessel volume %.3f m3, train volume %.2f m3 (%d vessels)\n', V_ves, V_tr, nVtr);
fprintf('permeate per train at %.2f LMH: %.1f m3/h\n\n', double(E.Jset(1)), Qp_min);

%% ====================== 3.  PART A - LOSSES  ==========================
cases = {'low','intermediate','high'};
lossPerStart = Qp_min*T_DUMP/60 + N_FLUSH*V_tr;            % m3 per start/stop cycle

fprintf('%-12s %6s %7s %10s %8s |', 'strategy', 'P', 'starts', 'water', 'LCOW');
for c = 1:3, fprintf(' %-26s|', cases{c}); end
fprintf('\n');
for s = 1:numel(names)
    Lc = squeeze(G.LCOW(s,ik,:))';  Wc = squeeze(G.water(s,ik,:))';
    Sc = squeeze(G.starts(s,ik,:))';
    [L0, ip] = min(Lc);
    fprintf('%-12s %6d %7d %10.0f %8.4f |', names{s}, Pg(ip), Sc(ip), Wc(ip), L0);
    for c = 1:3
        lost = Sc(ip) * lossPerStart(c);
        Ln   = L0 * Wc(ip) / (Wc(ip) - lost);   % costs unchanged, less water sold
        fprintf(' lost %4.1f%%  LCOW %.4f (%+.1f%%)|', 100*lost/Wc(ip), Ln, 100*(Ln/L0-1));
    end
    fprintf('\n');
end

% optimum PV with losses included (max-water strategy)
for c = [2 3]
    Lc = squeeze(G.LCOW(1,ik,:))';  Wc = squeeze(G.water(1,ik,:))';
    Sc = squeeze(G.starts(1,ik,:))';
    Ln = Lc .* Wc ./ (Wc - Sc*lossPerStart(c));
    [m, ip] = min(Ln);
    fprintf('max water, %s losses: optimum %d kWp, LCOW %.4f\n', cases{c}, Pg(ip), m);
end

%% ====================== 4.  PART B - PRODUCTION PROFILE  ==============
V  = load(PVFILE);  pv = V.pv;
doy_sw = day(E.dates(:), 'dayofyear');
map = nan(365,1);
for dd = 1:365
    kk = find(doy_sw == dd, 1, 'first');
    if ~isempty(kk), map(dd) = kk; end
end
keep = year(pv.time) == BASE_YEAR;
tt   = pv.time(keep);
doy  = day(tt, 'dayofyear');  doy(doy == 366) = 365;
swi  = map(doy);
pu   = pv.p_unit(keep);

w = hourlyWater(P_DETAIL, K_PLANT, double(E.Qp_set(:)), double(E.Pel), ...
                logical(E.okSpd), pu, swi);
dW = accumarray(day(tt,'dayofyear'), w(:));
mW = accumarray(month(tt), w(:));
fprintf('\n--- production of %d kWp, %d trains, solar year %d ---\n', P_DETAIL, K_PLANT, BASE_YEAR);
fprintf('annual            : %.0f m3\n', sum(w));
fprintf('daily             : %.0f - %.0f m3/d (mean %.0f)\n', min(dW), max(dW), mean(dW));
fprintf('days with no water: %d,  days below half the mean: %d\n', sum(dW == 0), sum(dW < 0.5*mean(dW)));
fprintf('monthly (10^3 m3) : %s\n', mat2str(round(mW'/1e3, 1)));
fprintf('lowest / highest month: %.2f\n', min(mW)/max(mW));

%% ====================== LOCAL FUNCTIONS  ==============================
function water = hourlyWater(P, k, Qp, Pel, ok, pu, swIdx)
%  Same rule as dispatchYear in Optimize_Design.m (variable flux, no
%  minimum runtime), returning the hourly permeate in m3/h.
    nJ   = numel(Qp);  nH = numel(pu);
    mVec = kron((1:k)', ones(nJ,1));
    oVec = repmat((1:nJ)', k, 1);
    Pn   = mVec .* Pel(oVec, swIdx);
    Pav  = P * reshape(pu, 1, nH);
    feas = ok(oVec, swIdx) & (Pn <= Pav);
    q     = mVec .* Qp(oVec);
    score = q - 1e-6 * Pn;
    score(~feas) = -Inf;
    [best, ib] = max(score, [], 1);
    on = isfinite(best);
    water = zeros(1, nH);
    water(on) = reshape(q(ib(on)), 1, []);
end