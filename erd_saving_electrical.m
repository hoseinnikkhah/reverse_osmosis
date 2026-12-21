
clear; close all; clc;

NOERD_FILE = 'pump_operating_Conv_7e_96v_R35_k3.mat';   % from pump_oprating.m
ERD_FILE   = 'erd_operating_Conv_7e_96v_R35_k3.mat';    % from erdOperating.m

N = load(NOERD_FILE);
E = load(ERD_FILE);
assert(numel(N.SEC_el) == numel(E.SEC_el), 'The two files cover different days');

sec_no  = N.SEC_el(:);          % kWh/m3, electrical, no ERD
sec_erd = E.SEC_el(:);          % kWh/m3, electrical, with ERD
saving  = 1 - sec_erd ./ sec_no;

fprintf('Electrical SEC at design flux (min / mean / max over the year)\n');
fprintf('  no ERD   : %.2f / %.2f / %.2f kWh/m3\n', min(sec_no),  mean(sec_no),  max(sec_no));
fprintf('  with ERD : %.2f / %.2f / %.2f kWh/m3\n', min(sec_erd), mean(sec_erd), max(sec_erd));
fprintf('  saving   : %.1f / %.1f / %.1f %%\n', 100*min(saving), 100*mean(saving), 100*max(saving));

figure('Name','ERD saving - electrical','Color','w','Position',[100 300 760 420]);
hold on; grid on; box on;
plot(E.dates, sec_no,  'r-', 'LineWidth', 1.8, 'DisplayName', 'without ERD (electrical)');
plot(E.dates, sec_erd, 'k-', 'LineWidth', 1.8, 'DisplayName', 'with ERD (electrical)');
ylabel('SEC_{el}  (kWh/m^3)');  xlabel('date');
ylim([0 1.15*max(sec_no)]);
legend('Location', 'best', 'Box', 'off');
title(sprintf(['Electrical specific energy with and without ERD - design flux %.1f LMH\n' ...
               'HP pump + booster, incl. motor and drive; mean saving %.0f %%'], ...
               E.d.J_design, 100*mean(saving)));
