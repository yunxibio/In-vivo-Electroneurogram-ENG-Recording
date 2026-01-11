clc; clear all; close all;

[file, path] = uigetfile({'*.csv', 'CSV文件 (*.csv)'}, '选择原始CSV文件');
if isequal(file, 0), error('未选择文件'); end
file_full = fullfile(path, file);

sample_hz = 5000;
baseline_dur = 1;
segment_duration = 1;

fprintf('\n===== 开始基线校正处理 =====\n');

try
    fid = fopen(file_full, 'r', 'n', 'GBK');
catch
    fid = fopen(file_full, 'r');
end

if fid == -1
    error('无法打开文件！请检查：%s', file_full);
end

all_raw_lines = {};
all_voltages = [];
line_num = 0;

while ~feof(fid)
    line = fgetl(fid);
    line_num = line_num + 1;
    all_raw_lines{line_num} = line;
    
    if line_num <= 3
        continue;
    end
    
    line = strrep(line, '"', '');
    parts = split(line, ',');
    if isempty(parts)
        parts = split(line, '\t');
    end
    parts = strtrim(parts);
    
    volt_val = NaN;
    if length(parts) >= 3 && ~isempty(parts{3})
        volt_val = str2double(parts{3});
    end
    if ~isnan(volt_val)
        all_voltages = [all_voltages, volt_val];
    end
end
fclose(fid);

fprintf('提取到电压值数量：%d\n', length(all_voltages));
if length(all_voltages) == 0
    error('未提取到任何电压值！请检查数据格式');
end

baseline_pts = sample_hz * baseline_dur;
baseline_volt = all_voltages(1:min(baseline_pts, length(all_voltages)));
baseline_abs = abs(baseline_volt);
threshold = prctile(baseline_abs, 80);

fprintf('基线数据点数：%d\n', length(baseline_volt));
fprintf('90%%分位阈值：%.4f uV\n', threshold);
if length(baseline_volt) < baseline_pts
    warning('基线数据不足%d个，仅用%d个计算', baseline_pts, length(baseline_volt));
end

output_rows = line_num - 3;
output_cell = cell(output_rows + 3, 4);

output_cell(1, 1) = {all_raw_lines{1}};
output_cell(2, 1) = {all_raw_lines{2}};
output_cell(3, :) = {'序号', '时间', '原始电压(uV)', '处理后电压(uV)'};

processed_volt = zeros(length(all_voltages), 1);

for i = 4:size(output_cell, 1)
    raw_line_idx = i;
    if raw_line_idx > length(all_raw_lines)
        break;
    end
    
    line = strrep(all_raw_lines{raw_line_idx}, '"', '');
    parts = split(line, ',');
    if isempty(parts)
        parts = split(line, '\t');
    end
    parts = strtrim(parts);
    
    if length(parts)>=1 && ~isempty(parts{1})
        output_cell(i, 1) = {parts{1}};
    else
        output_cell(i, 1) = {''};
    end
    
    if length(parts)>=2 && ~isempty(parts{2})
        output_cell(i, 2) = {parts{2}};
    else
        output_cell(i, 2) = {''};
    end
    
    if length(parts)>=3 && ~isempty(parts{3})
        output_cell(i, 3) = {parts{3}};
    else
        output_cell(i, 3) = {''};
    end
    
    volt_idx = i-3;
    if volt_idx <= length(all_voltages)
        raw_val = all_voltages(volt_idx);
        if abs(raw_val) < threshold
            processed_val = 0;
        else
            processed_val = raw_val - sign(raw_val)*threshold;
        end
        
        output_cell(i, 4) = {sprintf('%.2f', processed_val)};
        processed_volt(volt_idx) = processed_val;
    end
end

[~, filename_noext, ~] = fileparts(file);
output_xlsx = fullfile(path, [filename_noext, '_processed.xlsx']);

fprintf('\n===== 保存处理后的数据 =====\n');
try
    writecell(output_cell, output_xlsx, 'WriteMode', 'overwrite');
    fprintf('处理后的数据已保存到: %s\n', output_xlsx);
catch ME
    output_csv = fullfile(path, [filename_noext, '_processed.csv']);
    writecell(output_cell, output_csv, 'Delimiter', ',');
    fprintf('XLSX保存失败，已保存为CSV：%s\n', output_csv);
    fprintf('错误信息：%s\n', ME.message);
end

fprintf('计算规则：\n1. |原始电压|<%.4f → 0\n2. |原始电压|≥%.4f → 原始值±%.4f（正数-，负数+）\n', ...
    threshold, threshold, threshold);

fprintf('\n\n===== 第二步：开始频率分析 =====\n');

total_sample_num = length(processed_volt);
total_seconds = total_sample_num / sample_hz;
fprintf('数据信息：\n');
fprintf('  总数据点数：%d\n', total_sample_num);
fprintf('  采样率：%d Hz\n', sample_hz);
fprintf('  总时长：%.2f 秒 (%.2f 分钟)\n', total_seconds, total_seconds/60);
fprintf('  1秒分段数：%d\n', floor(total_sample_num/(sample_hz*segment_duration)));

fprintf('\n开始频率分析（1秒分段）...\n');
[frequency_per_second, cycles_per_segment, segment_info] = EEG_freq_analysis(processed_volt, sample_hz, segment_duration);

figure(1);
set(gcf, 'Position', [100 100 1200 400]);
time_axis = (0:min(5*sample_hz, total_sample_num)-1) / sample_hz;
plot(time_axis, processed_volt(1:min(5*sample_hz, total_sample_num)), 'b-', 'LineWidth', 1);
xlabel('时间 (秒)');
ylabel('处理后电压 (uV)');
grid on;
title('基线校正后肌电电压（前5秒）');

figure(2);
set(gcf, 'Position', [100 100 1200 400]);
seconds_axis = 1:length(frequency_per_second);
bar(seconds_axis, frequency_per_second, 'b');
xlabel('时间 (秒)');
ylabel('频率 (Hz)');
grid on;
title('肌电信号频率（每秒周期数）');

hold on;
plot(seconds_axis, frequency_per_second, 'r-', 'LineWidth', 2);
hold off;

fprintf('\n==================== 前39秒频率数据 ====================\n');
for i = 1:min(39, length(frequency_per_second))
    fprintf('第 %2d 秒：%6.2f Hz\n', i, frequency_per_second(i));
end
fprintf('=======================================================\n');

fprintf('\n==================== 统计信息 ====================\n');
fprintf('平均频率：%.2f Hz\n', mean(frequency_per_second));
fprintf('最大频率：%.2f Hz\n', max(frequency_per_second));
fprintf('最小频率：%.2f Hz\n', min(frequency_per_second));
fprintf('频率标准差：%.2f Hz\n', std(frequency_per_second));
fprintf('分析总秒数：%d 秒\n', length(frequency_per_second));
fprintf('================================================\n');

fprintf('\n===== 保存频率分析结果 =====\n');
try
    result_table = table((1:length(frequency_per_second))', frequency_per_second, ...
        'VariableNames', {'秒数', '频率_Hz'});
    
    save_filename = fullfile(path, [filename_noext, '_频率分析结果.xlsx']);
    writetable(result_table, save_filename, 'Sheet', '每秒频率');
    fprintf('每秒频率结果已保存到: %s (Sheet: 每秒频率)\n', save_filename);
    
    segment_seconds = (0:length(cycles_per_segment)-1)' * segment_duration;
    segment_end_seconds = (1:length(cycles_per_segment))' * segment_duration;
    segment_table = table((1:length(cycles_per_segment))', segment_seconds, segment_end_seconds, cycles_per_segment, ...
        'VariableNames', {'分段序号', '开始时间_秒', '结束时间_秒', '周期数'});
    
    writetable(segment_table, save_filename, 'Sheet', '每1秒周期数');
    fprintf('每1秒周期数已保存到: %s (Sheet: 每1秒周期数)\n', save_filename);
    
    stats_data = {
        '总数据点数', total_sample_num;
        '采样率_Hz', sample_hz;
        '总时长_秒', total_seconds;
        '基线阈值_uV', threshold;
        '平均频率_Hz', mean(frequency_per_second);
        '最大频率_Hz', max(frequency_per_second);
        '最小频率_Hz', min(frequency_per_second);
        '频率标准差', std(frequency_per_second);
        '分析总秒数', length(frequency_per_second);
    };
    stats_table = cell2table(stats_data, 'VariableNames', {'参数', '数值'});
    writetable(stats_table, save_filename, 'Sheet', '统计信息');
    fprintf('统计信息已保存到: %s (Sheet: 统计信息)\n', save_filename);
    
catch ME_save
    fprintf('保存Excel时出错: %s\n', ME_save.message);
    
    fprintf('尝试保存为CSV文件...\n');
    
    try
        csv1_filename = fullfile(path, [filename_noext, '_每秒频率结果.csv']);
        writetable(result_table, csv1_filename);
        fprintf('每秒频率结果已保存为CSV: %s\n', csv1_filename);
        
        csv2_filename = fullfile(path, [filename_noext, '_每1秒周期数.csv']);
        writetable(segment_table, csv2_filename);
        fprintf('每1秒周期数已保存为CSV: %s\n', csv2_filename);
        
    catch ME_csv
        fprintf('保存CSV时出错: %s\n', ME_csv.message);
        
        mat_filename = fullfile(path, [filename_noext, '_频率分析结果.mat']);
        save(mat_filename, 'frequency_per_second', 'cycles_per_segment', 'processed_volt', 'sample_hz', 'total_seconds', 'threshold');
        fprintf('分析结果已保存为MAT文件: %s\n', mat_filename);
    end
end

fprintf('\n============ 程序执行完成 ============\n');
fprintf('基线校正文件: %s\n', output_xlsx);
fprintf('频率分析文件: %s\n', save_filename);

function [frequency_per_second, cycles_per_segment, segment_info] = EEG_freq_analysis(EEG_rawdata, Fs, segment_duration)

samples_per_segment = Fs * segment_duration;
total_samples = length(EEG_rawdata);
total_segments = floor(total_samples / samples_per_segment);

max_segments_to_analyze = 39;
if total_segments > max_segments_to_analyze
    total_segments = max_segments_to_analyze;
end

cycles_per_segment = zeros(total_segments, 1);
segment_info = cell(total_segments, 3);

fprintf('频率分析参数：\n');
fprintf('  采样率：%d Hz\n', Fs);
fprintf('  分段时长：%.1f 秒\n', segment_duration);
fprintf('  每段采样点数：%d\n', samples_per_segment);
fprintf('  分析分段数：%d（前%.1f秒）\n', total_segments, total_segments * segment_duration);
fprintf('\n');

for seg_idx = 1:total_segments
    start_sample = (seg_idx-1) * samples_per_segment + 1;
    end_sample = seg_idx * samples_per_segment;
    
    if end_sample > total_samples
        break;
    end
    
    segment_data = EEG_rawdata(start_sample:end_sample);
    
    cycle_count = count_cycles_in_segment(segment_data);
    cycles_per_segment(seg_idx) = cycle_count;
    
    segment_info{seg_idx, 1} = seg_idx;
    segment_info{seg_idx, 2} = segment_data;
    segment_info{seg_idx, 3} = cycle_count;
end

frequency_per_second = cycles_per_segment;

fprintf('\n频率分析完成！\n');
end

function cycle_count = count_cycles_in_segment(data)

cycle_count = 0;
n = length(data);
i = 1;

while i <= n
    while i <= n && data(i) == 0
        i = i + 1;
    end
    
    if i <= n
        start_idx = i;
        has_positive = false;
        has_negative = false;
        
        while i <= n && data(i) ~= 0
            if data(i) > 0
                has_positive = true;
            elseif data(i) < 0
                has_negative = true;
            end
            i = i + 1;
        end
        
        end_idx = i - 1;
        
        if has_positive && has_negative
            if check_zero_crossing(data(start_idx:end_idx))
                cycle_count = cycle_count + 1;
            end
        end
    end
end
end

function has_crossing = check_zero_crossing(segment)

has_crossing = false;
for i = 2:length(segment)
    if segment(i-1) * segment(i) < 0
        has_crossing = true;
        break;
    end
end
end