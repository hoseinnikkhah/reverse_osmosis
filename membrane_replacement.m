clear; clc;
fprintf('>>> running membrane_replacement.m  (explicit membrane replacement case)\n');
%  Adds an explicit membrane replacement cost on top of the LCOW from
%  LCOW_Economics.m. Note: the lumped variable O&M of the base case already
%  contains part of the membrane cost, so this is an upper bound.

%% ====================== SETTINGS  =====================================
LCOWFILE  = 'lcow_Conv_7e_96v_R35_k3.mat';   % from LCOW_Economics.m (250 kWp grid)
P_DESIGN  = 4250;          % kWp
N_ELEM    = 672;           % 96 vessels x 7 elements
EL_PRICE  = 1016;          % EUR2022 per element  <-- put the price and source you use
LIFE      = [7 5 3];       % yr between full replacements
% -----------------------------------------------------------------------

S = load(LCOWFILE);
p = S.p;  c = S.Y(1).c;  W = S.Y(1).W;  Pk = S.Pk(:);
k = find(Pk == P_DESIGN, 1);
assert(~isempty(k), 'P_DESIGN not in the PV grid of %s - rerun pvdispatch.m with the 250 kWp grid', LCOWFILE);

a     = p.i*(1+p.i)^p.N / ((1+p.i)^p.N - 1);     % CRF
C_set = N_ELEM * EL_PRICE;                        % EUR per full replacement
L0    = c.LCOW(k);

fprintf('base LCOW at %d kWp: %.4f EUR/m3 (%.0f m3/yr)\n', P_DESIGN, L0, W(k));
fprintf('one full replacement: %.0f kEUR\n\n', C_set/1e3);
fprintf('%6s | %-28s | %-28s\n', 'life', 'discounted events', 'uniform yearly cost');
for L = LIFE
    tRep  = L : L : p.N-1;                              % replacement years
    pvf   = sum((1+p.i).^(-tRep));                      % present-value factor
    dDisc = C_set * pvf * a / W(k);                     % EUR/m3
    dUnif = C_set / L / W(k);                           % EUR/m3
    fprintf('%4d yr | %.3f EUR/m3 (%+5.1f %%)       | %.3f EUR/m3 (%+5.1f %%)\n', ...
            L, L0+dDisc, 100*dDisc/L0, L0+dUnif, 100*dUnif/L0);
end