clear; close all; clc;
fprintf('>>> running lcowEconomics.m\n');

%% ====================== 1.  SETTINGS  =================================
% ---- edit this block only ---------------------------------------------
ERDFILE   = 'erd_operating_Conv_7e_96v_R35_k3.mat';
PVFILE    = 'pv_generation.mat';
DISPFILES = {'pv_dispatch_Conv_7e_96v_R35_k3_2021.mat'};
            % first file = base case.  Add the 2020 and 2022 dispatch runs
            % to get the inter-annual band on LCOW.

%  CAPEX: top-down, specific SWRO cost x design capacity (Janowitz 2025).
%  OPEX : lumped, one variable cost per m3 of permeate (Janowitz 2025),
%         covering chemicals, membrane replacement, cartridges and disposal.
OPEX_METHOD = "lumped";      % kept as a saved flag for Optimize_Design.m

CURRENCY  = "EUR";           % "EUR" or "USD"
COST_YEAR = 2022;            % cost basis.  Values from other years are
                             % escalated with the CEPCI in their own currency,
                             % then converted at the COST_YEAR exchange rate.
SENS_FRAC = 0.30;            % +/- range on cost items in the tornado
I_RANGE   = [0.02 0.07];     % real discount-rate range (Janowitz 2025);
                             % IRENA 2025 gives 4.2 % real for European PV
OMPV_LOW  = 7.3;             % USD2024/kW/yr, IRENA 2025 Europe O&M survey,
                             % low end of the PV O&M sensitivity

% Chemical Engineering Plant Cost Index, annual average
CEPCI = [ 2022  816.0        % Chem. Eng. annual average 2022
          2023  797.9        % Chem. Eng. annual average 2023
          2024  800.0   ];     % <-- ENTER the 2024 annual average (Chem. Eng.,
                             %     2025 annual-average article); the script
                             %     stops with an error until it is filled in
% ECB euro reference rate, annual average, USD per 1 EUR
FX_USD_PER_EUR = [ 2022  1.0530
                   2023  1.0813
                   2024  1.0824 ];

%  'CUR' in a unit is the parameter's own currency (column 4).
%  name           value   unit                cur    cost yr  tag    source
PAR = {
 'i'              0.06    '1/yr'              '-'    NaN      'LIT'  'Qudah et al. 2025, Sec. 4.2'
 'N'              25      'yr'                '-'    NaN      'LIT'  'Qudah et al. 2025, Sec. 4.2; Janowitz et al. 2025, Table 2; IRENA 2025, Table A1'
 'c_RO_spec'      1037    'CUR/(m3/d)'        'USD'  2022     'LIT'  'Janowitz et al. 2025, Table 2 (cost year not stated; taken as their PV cost basis, 2022)'
 'om_fix_plant'   0.03    '1/yr of C_RO'      '-'    NaN      'LIT'  'Janowitz et al. 2025, Table 2'
 'om_fix_infra'   0.01    '1/yr of C_RO'      '-'    NaN      'LIT'  'Janowitz et al. 2025, Table 2'
 'c_labour'       0.04    'CUR/(m3/d)/d'      'USD'  2022     'LIT'  'Janowitz et al. 2025, Table 2 (per m3/d of design capacity, per day)'
 'c_var'          0.10    'CUR/m3 produced'   'USD'  2022     'LIT'  'Janowitz et al. 2025, Table 2 (chemicals, membranes, cartridges, disposal)'
 'c_PV'           779     'CUR/kWp'           'USD'  2024     'LIT'  'IRENA 2025 (RPGC 2024), Table 3.1: Europe weighted-average utility-scale total installed cost, per kW DC'
 'om_PV'          20.7    'CUR/kWp/yr'        'USD'  2024     'LIT'  'IRENA 2025 (RPGC 2024), Table A4: OECD O&M assumption for 2024'
 'c_inv'          0       'CUR/kW_ac'         'USD'  2024     'LIT'  'Included in the IRENA total installed cost (module and inverter hardware)'
 'c_inv_rep'      650     'CUR/kW_ac'         'USD'  2023     'LIT'  'Qudah et al. 2025, Sec. 3.3'
 'L_inv'          15      'yr'                '-'    NaN      'LIT'  'Qudah et al. 2025, Sec. 3.3'
 };
% -----------------------------------------------------------------------

CUR = char(CURRENCY);
assert(any(strcmp(CUR, {'EUR','USD'})), 'lcowEconomics: CURRENCY must be "EUR" or "USD"');
SYM = char(8364);  if strcmp(CUR,'USD'), SYM = '$'; end

Ptab = cell2table(PAR, 'VariableNames', ...
       {'name','value','unit','currency','cost_year','tag','source'});
nPar  = height(Ptab);
money = ismember(Ptab.currency, {'USD','EUR'});
fac   = ones(nPar,1);
for r = find(money)'
    fac(r) = costFactor(Ptab.currency{r}, Ptab.cost_year(r), CUR, COST_YEAR, CEPCI, FX_USD_PER_EUR);
end
tmpl             = Ptab.unit;
Ptab.unit        = cellfun(@(u,c) strrep(u,'CUR',c), tmpl, Ptab.currency, 'uni', 0);
Ptab.unit_basis  = cellfun(@(u) strrep(u,'CUR',CUR), tmpl, 'uni', 0);
Ptab.factor      = fac;
Ptab.value_basis = Ptab.value .* fac;
p = cell2struct(num2cell(Ptab.value_basis), Ptab.name, 1);   % every money value in CUR of COST_YEAR

omPV_pub = Ptab.value(strcmp(Ptab.name, 'om_PV'));           % published value, for the tornado

%% ====================== 2.  LOAD  =====================================
E = load(ERDFILE);
V = load(PVFILE);

nY = numel(DISPFILES);
DS = cell(nY,1);  yrs = zeros(nY,1);
for y = 1:nY
    DS{y}  = load(DISPFILES{y});
    yrs(y) = double(DS{y}.PV_YEAR);
end
Pk = double([DS{1}.res.P_peak]');   nP = numel(Pk);
for y = 2:nY
    assert(isequal(double([DS{y}.res.P_peak]'), Pk), ...
        'lcowEconomics: %s uses a different P_SWEEP from the base case', DISPFILES{y});
end

%% ============ 3.  DESIGN QUANTITIES FROM THE MODEL  ===================
kt    = double(E.k_trains);
R     = double(E.d.R_set);
nVess = double(E.d.n_vess);
Jset  = double(E.Jset(:));
Qp_d  = interp1(Jset, double(E.Qp_set(:)), double(E.d.J_design));   % m3/h per train
Cap   = kt * Qp_d * 24;                                              % m3/d
pu_max = max(V.pv.p_unit);                  % kW_ac per kWp, all solar years

%% ============ 4.  SWRO CAPITAL  (CUR)  ================================
C_RO  = p.c_RO_spec * Cap;                  % top-down
C_top = C_RO;                               % kept for older scripts

%% ============ 5.  LCOW FOR EVERY PV CAPACITY  =========================
Y = struct('year', num2cell(yrs));
for y = 1:nY
    r = DS{y}.res;
    W = double([r.water]');                 % m3/yr
    Y(y).W    = W;
    Y(y).util = double([r.util]');
    Y(y).SEC  = double([r.SEC]');           % kWh/m3
    Y(y).c    = lcowCore(p, Pk, W, C_RO, Cap, pu_max);
end
c = Y(1).c;   W = Y(1).W;
[LCOWmin, iOpt] = min(c.LCOW);
Popt = Pk(iOpt);

%% ============ 6.  SENSITIVITY AT THE OPTIMUM  =========================
%  label                    key          low factor             high factor
sens = {
 'discount rate i'          'i'          I_RANGE(1)/p.i         I_RANGE(2)/p.i
 'SWRO CAPEX'               'C_RO'       1-SENS_FRAC            1+SENS_FRAC
 'PV CAPEX'                 'c_PV'       1-SENS_FRAC            1+SENS_FRAC
 'PV O&M'                   'om_PV'      OMPV_LOW/omPV_pub      1+SENS_FRAC
 'SWRO fixed O&M + labour'  'om_fix'     1-SENS_FRAC            1+SENS_FRAC
 'variable O&M'             'c_var'      1-SENS_FRAC            1+SENS_FRAC
 'inverter replacement'     'c_inv_rep'  1-SENS_FRAC            1+SENS_FRAC
 };
nS = size(sens,1);   Lr = zeros(nS,2);
for s = 1:nS
    for e = 1:2
        q = p;  CR = C_RO;  f = sens{s,2+e};
        switch sens{s,2}
            case 'C_RO'
                CR = C_RO * f;
            case 'om_fix'
                q.om_fix_plant = p.om_fix_plant * f;
                q.om_fix_infra = p.om_fix_infra * f;
                q.c_labour     = p.c_labour * f;
            otherwise
                q.(sens{s,2}) = p.(sens{s,2}) * f;
        end
        cc = lcowCore(q, Pk(iOpt), W(iOpt), CR, Cap, pu_max);
        Lr(s,e) = cc.LCOW;
    end
end

%% ====================== 7.  REPORT  ===================================
B   = sprintf('%s %d', CUR, COST_YEAR);            % cost-basis label
sep = repmat('=',1,86);  dash = repmat('-',1,86);
fprintf('\n%s\nLCOW  -  all money in %s,  CAPEX top-down,  OPEX lumped\n%s\n', sep, B, dash);

fprintf('cost basis conversion (escalate with CEPCI, then convert at the %d rate):\n', COST_YEAR);
fprintf('  %-13s %10s %-18s %6s %8s %12s %-18s\n', 'parameter', 'published', 'unit', 'year', ...
        'factor', 'basis', 'unit');
for r = find(money)'
    fprintf('  %-13s %10.4g %-18s %6d %8.4f %12.4g %-18s\n', Ptab.name{r}, Ptab.value(r), ...
            Ptab.unit{r}, Ptab.cost_year(r), Ptab.factor(r), Ptab.value_basis(r), Ptab.unit_basis{r});
end
fprintf('%s\n', dash);

fprintf('plant : %d x %d vessels, R = %.0f %%, %d trains, design flux %.1f LMH\n', ...
        double(E.d.n_elem), nVess, 100*R, kt, double(E.d.J_design));
fprintf('design capacity            : %10.0f m3/d\n', Cap);
fprintf('CRF (i = %.1f %%, N = %d yr) : %10.4f 1/yr\n', 100*p.i, p.N, ...
        p.i*(1+p.i)^p.N/((1+p.i)^p.N-1));
fprintf('SWRO CAPEX, top-down       : %10.2f M%s  (%.0f %s per m3/d)\n', C_RO/1e6, CUR, p.c_RO_spec, CUR);
fprintf('%s\n', dash);
fprintf('%6s %10s %6s %7s %7s | %6s %6s %6s %6s %6s %6s\n', 'P', 'permeate', 'util', 'SEC', 'LCOW', ...
        'capRO', 'capPV', 'omRO', 'omPV', 'repInv', 'var');
fprintf('%6s %10s %6s %7s %7s | %s\n', 'kWp', 'm3/yr', '%', 'kWh/m3', [CUR '/m3'], ...
        sprintf('<------- contributions, %s/m3 ------->', CUR));
for k = 1:nP
    fprintf('%6d %10.0f %6.1f %7.3f %7.3f | %6.3f %6.3f %6.3f %6.3f %6.3f %6.3f%s\n', ...
        Pk(k), W(k), 100*Y(1).util(k), Y(1).SEC(k), c.LCOW(k), ...
        c.capRO(k)/W(k), c.capPV(k)/W(k), c.omRO(k)/W(k), c.omPV(k)/W(k), ...
        c.repInv(k)/W(k), c.var(k)/W(k), repmat('  <- min', 1, double(k==iOpt)));
end
fprintf('%s\n', dash);
fprintf('minimum LCOW %.4f %s/m3 (%s) at %d kWp  (PV/SWRO = %.2f kWp per m3/h of capacity)\n', ...
        LCOWmin, CUR, B, Popt, Popt/(Cap/24));
fprintf('annual cost at the minimum : %.1f k%s/yr for %.0f m3/yr\n', c.total(iOpt)/1e3, CUR, W(iOpt));
fprintf('  capRO %.1f | capPV %.1f | omRO %.1f | omPV %.1f | repInv %.1f | var %.1f  (k%s/yr)\n', ...
        c.capRO(iOpt)/1e3, c.capPV(iOpt)/1e3, c.omRO(iOpt)/1e3, c.omPV(iOpt)/1e3, ...
        c.repInv(iOpt)/1e3, c.var(iOpt)/1e3, CUR);
if iOpt == 1 || iOpt == nP
    warning('LCOW minimum is at the edge of P_SWEEP (%d kWp): extend the sweep in pvDispatch.m', Popt);
end
if nY > 1
    Lopt = arrayfun(@(s) s.c.LCOW(iOpt), Y);
    fprintf('inter-annual band at %d kWp : %.3f - %.3f %s/m3 (solar years %s)\n', ...
            Popt, min(Lopt), max(Lopt), CUR, mat2str(yrs'));
end
fprintf('\nsensitivity at %d kWp (design held fixed), %s/m3:\n', Popt, CUR);
for s = 1:nS
    fprintf('  %-26s %.3f / %.3f\n', sens{s,1}, Lr(s,1), Lr(s,2));
end
fprintf('%s\n\n', sep);

%% ====================== 8.  FIGURES  ==================================
lblL = sprintf('LCOW  (%s_{%d}/m^3)', SYM, COST_YEAR);

figure('Name','lcow 1/3 - LCOW against PV capacity','Color','w','Position',[60 300 760 480]);
yyaxis left;  hold on;  grid on;  box on;
for y = 1:nY
    plot(Pk, Y(y).c.LCOW, 'o-', 'LineWidth', 1.8 - 0.6*(y>1));
end
plot(Popt, LCOWmin, 'kp', 'MarkerSize', 14, 'MarkerFaceColor', 'y');
ylabel(lblL);
yyaxis right;
plot(Pk, W/1e3, 's--', 'LineWidth', 1.2);
ylabel('annual permeate  (10^3 m^3/yr)');
xlabel('installed PV capacity  (kWp)');
legend([arrayfun(@(v) sprintf('LCOW, solar year %s', num2str(v)), yrs', 'uni', 0), ...
        {'minimum', 'permeate'}], 'Location', 'north', 'Box', 'off');
title('Small arrays leave the SWRO idle; large arrays are curtailed');

figure('Name','lcow 2/3 - cost structure','Color','w','Position',[840 300 760 480]);
comp = [c.capRO c.capPV c.omRO c.omPV c.repInv c.var] ./ W;
lab  = {'SWRO capital','PV capital','SWRO fixed O&M','PV O&M', ...
        'inverter replacement','variable O&M'};
use  = any(comp > 0, 1);
bar(1:nP, comp(:,use), 'stacked');  grid on;  box on;
xticks(1:nP);  xticklabels(string(Pk));  xtickangle(45);
xlabel('installed PV capacity  (kWp)');  ylabel(lblL);
legend(lab(use), 'Location', 'northeast', 'Box', 'off');
title('SWRO capital is spread over more water as PV grows');

figure('Name','lcow 3/3 - sensitivity','Color','w','Position',[60 60 760 420]);
[~, ord] = sort(abs(Lr(:,2) - Lr(:,1)));
base = LCOWmin;
hold on;  grid on;  box on;
barh(1:nS, Lr(ord,1) - base, 'FaceColor', [0.20 0.45 0.75]);
barh(1:nS, Lr(ord,2) - base, 'FaceColor', [0.85 0.40 0.10]);
yticks(1:nS);  yticklabels(sens(ord,1));
xlabel(sprintf('change in LCOW from %.3f %s_{%d}/m^3', base, SYM, COST_YEAR));
legend('low value', 'high value', 'Location', 'southeast', 'Box', 'off');
title(sprintf('Sensitivity at %d kWp', Popt));

%% ====================== 9.  SAVE  =====================================
[~, tag] = fileparts(ERDFILE);
tag = erase(tag, 'erd_operating_');
out = sprintf('lcow_%s.mat', tag);
CURRENCY     = string(CUR);
CAPEX_METHOD = "topdown";                   % kept for older scripts
save(out, 'Ptab', 'p', 'Pk', 'Y', 'yrs', 'C_RO', 'C_top', 'Cap', ...
     'Popt', 'LCOWmin', 'sens', 'Lr', 'CAPEX_METHOD', 'OPEX_METHOD', ...
     'COST_YEAR', 'CURRENCY', 'CEPCI', 'FX_USD_PER_EUR', 'DISPFILES', 'ERDFILE');
writetable(Ptab(:, {'name','value','unit','currency','cost_year','factor', ...
                    'value_basis','unit_basis','tag','source'}), 'lcow_parameters.csv');
fprintf('Saved %s and lcow_parameters.csv (cost basis %s)\n', out, B);

%% ====================== LOCAL FUNCTIONS  ==============================
function c = lcowCore(p, P, W, C_RO, Cap, pu_max)
%  Annual cost terms (CUR/yr) and LCOW (CUR/m3) for PV capacities P (kWp)
%  and annual permeate W (m3/yr), both column vectors of equal length.
%  Every money value in p is already in the cost basis.  Capital and the
%  discounted inverter replacement are annualised with the CRF.
    a     = p.i*(1+p.i)^p.N / ((1+p.i)^p.N - 1);      % 1/yr
    P_ac  = pu_max .* P;                               % kW_ac
    tRep  = p.L_inv : p.L_inv : p.N-1;
    pvRep = sum((1+p.i).^(-tRep));                     % present-value factor
    one   = ones(size(P));

    c.capRO  = C_RO * a * one;
    c.capPV  = (p.c_PV .* P + p.c_inv .* P_ac) * a;
    c.omRO   = ((p.om_fix_plant + p.om_fix_infra) * C_RO + p.c_labour * Cap * 365) * one;
    c.omPV   = p.om_PV .* P;
    c.repInv = p.c_inv_rep .* P_ac * pvRep * a;
    c.var    = p.c_var .* W;
    c.total  = c.capRO + c.capPV + c.omRO + c.omPV + c.repInv + c.var;
    c.LCOW   = c.total ./ W;
end

function f = costFactor(cur, yr, target, tyr, CEPCI, FX)
%  Multiplier taking a value in currency CUR of year YR to currency TARGET
%  of year TYR: escalate with CEPCI in the source currency, then convert at
%  the TYR average exchange rate (FX = USD per EUR).
    f = 1;
    if ~isnan(yr) && yr ~= tyr
        f = lookupYear(CEPCI, tyr, 'CEPCI') / lookupYear(CEPCI, yr, 'CEPCI');
    end
    if ~strcmp(cur, target)
        rate = lookupYear(FX, tyr, 'FX_USD_PER_EUR');
        if strcmp(cur, 'USD'), f = f / rate; else, f = f * rate; end
    end
end

function v = lookupYear(T, yr, name)
    row = T(:,1) == yr;
    if ~any(row) || isnan(T(row,2))
        error('lcowEconomics: no %s value for %d - add it to the %s table in SETTINGS', ...
              name, yr, name);
    end
    v = T(row,2);
end