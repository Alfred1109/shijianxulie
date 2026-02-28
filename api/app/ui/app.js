const els = {
  refreshRiskBtn: document.getElementById('refreshRiskBtn'),
  reloadQueueBtn: document.getElementById('reloadQueueBtn'),
  riskTier: document.getElementById('riskTier'),
  limit: document.getElementById('limit'),
  trendWindow: document.getElementById('trendWindow'),
  searchInput: document.getElementById('searchInput'),
  statusText: document.getElementById('statusText'),
  queueBody: document.getElementById('queueBody'),
  tableCount: document.getElementById('tableCount'),
  totalCount: document.getElementById('totalCount'),
  highCount: document.getElementById('highCount'),
  mediumCount: document.getElementById('mediumCount'),
  lowCount: document.getElementById('lowCount'),
  avgScore: document.getElementById('avgScore'),
  barHigh: document.getElementById('barHigh'),
  barMedium: document.getElementById('barMedium'),
  barLow: document.getElementById('barLow'),
  barHighLabel: document.getElementById('barHighLabel'),
  barMediumLabel: document.getElementById('barMediumLabel'),
  barLowLabel: document.getElementById('barLowLabel'),
  deptList: document.getElementById('deptList'),
  trendBars: document.getElementById('trendBars'),
  rate7: document.getElementById('rate7'),
  rate30: document.getElementById('rate30'),
  layer1Title: document.getElementById('layer1Title'),
  layer1Summary: document.getElementById('layer1Summary'),
  layer1Metrics: document.getElementById('layer1Metrics'),
  layer2Title: document.getElementById('layer2Title'),
  layer2Summary: document.getElementById('layer2Summary'),
  layer2Metrics: document.getElementById('layer2Metrics'),
  layer3Title: document.getElementById('layer3Title'),
  layer3Summary: document.getElementById('layer3Summary'),
  layer3Metrics: document.getElementById('layer3Metrics'),
  diagL1: document.getElementById('diagL1'),
  diagL2: document.getElementById('diagL2'),
  diagL3: document.getElementById('diagL3'),
  termDetailBody: document.getElementById('termDetailBody'),
  eventDetailBody: document.getElementById('eventDetailBody'),
  edgeDetailBody: document.getElementById('edgeDetailBody'),
  featureDetailBody: document.getElementById('featureDetailBody'),
  rowTemplate: document.getElementById('rowTemplate')
};

let rawRows = [];

function setStatus(text, isError = false) {
  els.statusText.textContent = `状态：${text}`;
  els.statusText.style.background = isError ? '#fde8e5' : '#ecf8f7';
  els.statusText.style.borderColor = isError ? '#f5c2ba' : '#c5e7e3';
}

function tierClass(tier) {
  if (tier === 'high') return 'tier-badge tier-high';
  if (tier === 'medium') return 'tier-badge tier-medium';
  return 'tier-badge tier-low';
}

function tierLabel(tier) {
  if (tier === 'high') return '高风险';
  if (tier === 'medium') return '中风险';
  return '低风险';
}

function fmtNumber(v, digits = 1) {
  if (v === null || v === undefined || Number.isNaN(Number(v))) return '-';
  return Number(v).toFixed(digits);
}

function pct(v) {
  return `${(Number(v || 0) * 100).toFixed(1)}%`;
}

function applyFilter(rows) {
  const q = els.searchInput.value.trim().toLowerCase();
  if (!q) return rows;
  return rows.filter((r) => {
    const name = (r.full_name || '').toLowerCase();
    const pid = (r.person_id || '').toLowerCase();
    return name.includes(q) || pid.includes(q);
  });
}

function render(rows) {
  const filtered = applyFilter(rows);
  const frag = document.createDocumentFragment();

  for (const row of filtered) {
    const clone = els.rowTemplate.content.cloneNode(true);
    clone.querySelector('.patient').textContent = row.full_name ? `${row.full_name} (${row.person_id.slice(0, 8)})` : row.person_id;
    clone.querySelector('.department').textContent = row.department || 'Unknown';
    const tierEl = clone.querySelector('.tier');
    tierEl.innerHTML = `<span class="${tierClass(row.risk_tier)}">${tierLabel(row.risk_tier)}</span>`;
    clone.querySelector('.score').textContent = fmtNumber(row.risk_score, 2);
    clone.querySelector('.glucose').textContent = fmtNumber(row.recent_glucose, 1);
    clone.querySelector('.creatinine').textContent = fmtNumber(row.creatinine_umol, 0);
    clone.querySelector('.htn').textContent = row.hypertension_flag === 1 ? '是' : '否';
    clone.querySelector('.reason').textContent = row.reason_text || '-';
    clone.querySelector('.action').textContent = row.next_action || '-';
    clone.querySelector('.time').textContent = row.as_of_time ? new Date(row.as_of_time).toLocaleString() : '-';
    frag.appendChild(clone);
  }

  els.queueBody.innerHTML = '';
  els.queueBody.appendChild(frag);
  els.tableCount.textContent = `${filtered.length} 条`;
  renderStats(filtered);
}

function renderStats(rows) {
  const total = rows.length;
  const high = rows.filter((x) => x.risk_tier === 'high').length;
  const medium = rows.filter((x) => x.risk_tier === 'medium').length;
  const low = rows.filter((x) => x.risk_tier === 'low').length;
  const avg = total ? rows.reduce((s, x) => s + (Number(x.risk_score) || 0), 0) / total : 0;

  els.totalCount.textContent = String(total);
  els.highCount.textContent = String(high);
  els.mediumCount.textContent = String(medium);
  els.lowCount.textContent = String(low);
  els.avgScore.textContent = avg.toFixed(2);

  const toPct = (n) => total ? ((n / total) * 100) : 0;
  const ph = toPct(high);
  const pm = toPct(medium);
  const pl = toPct(low);

  els.barHigh.style.width = `${ph}%`;
  els.barMedium.style.width = `${pm}%`;
  els.barLow.style.width = `${pl}%`;
  els.barHighLabel.textContent = `${ph.toFixed(1)}%`;
  els.barMediumLabel.textContent = `${pm.toFixed(1)}%`;
  els.barLowLabel.textContent = `${pl.toFixed(1)}%`;
}

function renderDepartmentSummary(rows) {
  const max = rows.length ? Math.max(...rows.map((r) => r.total_count)) : 1;
  const frag = document.createDocumentFragment();

  for (const row of rows) {
    const line = document.createElement('div');
    line.className = 'dept-row';

    const name = document.createElement('span');
    name.textContent = row.department;

    const track = document.createElement('div');
    track.className = 'dept-track';
    const fill = document.createElement('div');
    fill.className = 'dept-fill';
    fill.style.width = `${(row.total_count / max) * 100}%`;
    track.appendChild(fill);

    const value = document.createElement('strong');
    value.textContent = `${row.total_count} (${row.high_count}高)`;

    line.appendChild(name);
    line.appendChild(track);
    line.appendChild(value);
    frag.appendChild(line);
  }

  els.deptList.innerHTML = '';
  els.deptList.appendChild(frag);
}

function aggregateRate(rows, windowDays) {
  if (!rows.length) return 0;
  const sorted = [...rows].sort((a, b) => a.due_date.localeCompare(b.due_date));
  const take = sorted.slice(-windowDays);
  const due = take.reduce((s, x) => s + (x.due_count || 0), 0);
  const completed = take.reduce((s, x) => s + (x.completed_count || 0), 0);
  return due ? completed / due : 0;
}

function renderTrend(rows) {
  const maxRate = Math.max(0.01, ...rows.map((r) => Number(r.completion_rate || 0)));
  const frag = document.createDocumentFragment();

  for (const row of rows) {
    const line = document.createElement('div');
    line.className = 'trend-row';

    const date = document.createElement('span');
    date.textContent = row.due_date?.slice(5) || '--';

    const track = document.createElement('div');
    track.className = 'trend-track';
    const fill = document.createElement('div');
    fill.className = 'trend-fill';
    fill.style.width = `${(Number(row.completion_rate || 0) / maxRate) * 100}%`;
    track.appendChild(fill);

    const value = document.createElement('strong');
    value.textContent = pct(row.completion_rate);

    line.appendChild(date);
    line.appendChild(track);
    line.appendChild(value);
    frag.appendChild(line);
  }

  els.trendBars.innerHTML = '';
  els.trendBars.appendChild(frag);

  els.rate7.textContent = pct(aggregateRate(rows, 7));
  els.rate30.textContent = pct(aggregateRate(rows, 30));
}

function metricLabel(key) {
  const dict = {
    total_terms: '术语总量',
    mapped_terms: '已映射',
    unresolved_terms: '待审核',
    mapping_coverage_pct: '覆盖率(%)',
    persons: '患者数',
    encounters: '就诊数',
    events: '事件数',
    graph_nodes: '图节点',
    graph_edges: '图边',
    online_features: '在线特征',
  };
  return dict[key] || key;
}

function renderLayerMetrics(container, metrics) {
  const frag = document.createDocumentFragment();
  for (const [key, value] of Object.entries(metrics || {})) {
    const chip = document.createElement('div');
    chip.className = 'metric-chip';
    const label = document.createElement('span');
    label.textContent = metricLabel(key);
    const number = document.createElement('strong');
    number.textContent = typeof value === 'number' ? String(value) : (value ?? '-');
    chip.appendChild(label);
    chip.appendChild(number);
    frag.appendChild(chip);
  }
  container.innerHTML = '';
  container.appendChild(frag);
}

function renderSemanticOverview(data) {
  const l1 = data.layer1_terminology || {};
  const l2 = data.layer2_identity_event || {};
  const l3 = data.layer3_graph_feature || {};

  els.layer1Title.textContent = l1.title || 'L1 术语映射层';
  els.layer1Summary.textContent = l1.summary || '-';
  renderLayerMetrics(els.layer1Metrics, l1.metrics || {});

  els.layer2Title.textContent = l2.title || 'L2 主索引与事件层';
  els.layer2Summary.textContent = l2.summary || '-';
  renderLayerMetrics(els.layer2Metrics, l2.metrics || {});

  els.layer3Title.textContent = l3.title || 'L3 图谱与特征层';
  els.layer3Summary.textContent = l3.summary || '-';
  renderLayerMetrics(els.layer3Metrics, l3.metrics || {});

  const l1m = l1.metrics || {};
  const l2m = l2.metrics || {};
  const l3m = l3.metrics || {};
  els.diagL1.textContent = `覆盖率 ${Number(l1m.mapping_coverage_pct || 0).toFixed(1)}%`;
  els.diagL2.textContent = `${l2m.persons || 0} 患者 / ${l2m.events || 0} 事件`;
  els.diagL3.textContent = `${l3m.graph_nodes || 0} 节点 / ${l3m.online_features || 0} 特征`;
}

async function loadQueue() {
  const tier = els.riskTier.value;
  const limit = els.limit.value;
  const params = new URLSearchParams({ limit });
  if (tier) params.set('risk_tier', tier);

  const resp = await fetch(`/usecases/diabetes/queue?${params.toString()}`);
  if (!resp.ok) throw new Error(`queue request failed: ${resp.status}`);
  rawRows = await resp.json();
  render(rawRows);
}

async function loadDepartmentSummary() {
  const resp = await fetch('/usecases/diabetes/department-summary?limit=12');
  if (!resp.ok) throw new Error(`department-summary failed: ${resp.status}`);
  const rows = await resp.json();
  renderDepartmentSummary(rows);
}

async function loadTrend() {
  const days = els.trendWindow.value;
  const resp = await fetch(`/usecases/diabetes/followup-trend?days=${days}`);
  if (!resp.ok) throw new Error(`followup-trend failed: ${resp.status}`);
  const rows = await resp.json();
  renderTrend(rows);
}

async function loadSemanticOverview() {
  const resp = await fetch('/usecases/semantic-layer-overview');
  if (!resp.ok) throw new Error(`semantic-layer-overview failed: ${resp.status}`);
  const data = await resp.json();
  renderSemanticOverview(data);
}

function setBodyHtml(el, html) {
  if (!el) return;
  el.innerHTML = html;
}

async function loadTermDetails() {
  const resp = await fetch('/usecases/details/terminology?limit=20');
  if (!resp.ok) throw new Error(`terminology details failed: ${resp.status}`);
  const rows = await resp.json();
  const html = rows.map((r) => `
    <tr>
      <td>${r.terminology || '-'}</td>
      <td>${r.standard_code || '-'}</td>
      <td>${r.event_count ?? '-'}</td>
      <td>${r.last_seen ? new Date(r.last_seen).toLocaleString() : '-'}</td>
    </tr>
  `).join('');
  setBodyHtml(els.termDetailBody, html);
}

async function loadEventDetails() {
  const resp = await fetch('/usecases/details/events?limit=20');
  if (!resp.ok) throw new Error(`event details failed: ${resp.status}`);
  const rows = await resp.json();
  const html = rows.map((r) => `
    <tr>
      <td>${r.full_name || 'Unknown'}</td>
      <td>${r.department || 'Unknown'}</td>
      <td>${r.event_type || '-'}</td>
      <td>${r.terminology || '-'}:${r.standard_code || '-'}</td>
      <td>${r.value_num ?? r.value_text ?? '-'}</td>
      <td>${r.event_time ? new Date(r.event_time).toLocaleString() : '-'}</td>
    </tr>
  `).join('');
  setBodyHtml(els.eventDetailBody, html);
}

async function loadGraphFeatureDetails() {
  const resp = await fetch('/usecases/details/graph-features?limit=20');
  if (!resp.ok) throw new Error(`graph-feature details failed: ${resp.status}`);
  const data = await resp.json();
  const edges = data.edge_samples || [];
  const features = data.feature_samples || [];

  const edgeHtml = edges.map((r) => `
    <tr>
      <td>${r.src ? String(r.src).slice(0, 10) : '-'}</td>
      <td>${r.relation_type || '-'}</td>
      <td>${r.dst ? String(r.dst).slice(0, 24) : '-'}</td>
      <td>${r.event_time ? new Date(r.event_time).toLocaleString() : '-'}</td>
    </tr>
  `).join('');
  setBodyHtml(els.edgeDetailBody, edgeHtml);

  const featureHtml = features.map((r) => `
    <tr>
      <td>${r.entity_id ? String(r.entity_id).slice(0, 10) : '-'}</td>
      <td>${r.feature_name || '-'}</td>
      <td>${r.feature_value_num ?? r.feature_value_text ?? '-'}</td>
      <td>${r.as_of_time ? new Date(r.as_of_time).toLocaleString() : '-'}</td>
    </tr>
  `).join('');
  setBodyHtml(els.featureDetailBody, featureHtml);
}

async function loadAllDetails() {
  await Promise.all([loadTermDetails(), loadEventDetails(), loadGraphFeatureDetails()]);
}

async function refreshRisk() {
  setStatus('正在刷新风险快照...');
  const resp = await fetch('/usecases/diabetes/refresh', { method: 'POST' });
  if (!resp.ok) throw new Error(`refresh request failed: ${resp.status}`);
  const data = await resp.json();
  setStatus(`风险快照刷新完成，新增 ${data.refreshed_rows} 条`);
}

async function reloadAll(showStatus = true) {
  if (showStatus) setStatus('正在加载队列与看板...');
  await Promise.all([loadQueue(), loadDepartmentSummary(), loadTrend(), loadSemanticOverview(), loadAllDetails()]);
  if (showStatus) setStatus(`看板已更新（${rawRows.length} 条）`);
}

function wireEvents() {
  els.refreshRiskBtn.addEventListener('click', async () => {
    try {
      await refreshRisk();
      await reloadAll();
    } catch (err) {
      setStatus(`刷新失败：${err.message}`, true);
    }
  });

  els.reloadQueueBtn.addEventListener('click', async () => {
    try {
      await reloadAll();
    } catch (err) {
      setStatus(`加载失败：${err.message}`, true);
    }
  });

  els.riskTier.addEventListener('change', () => loadQueue().then(() => setStatus('筛选已应用')).catch((err) => setStatus(`加载失败：${err.message}`, true)));
  els.limit.addEventListener('change', () => reloadAll().catch((err) => setStatus(`加载失败：${err.message}`, true)));
  els.trendWindow.addEventListener('change', () => loadTrend().catch((err) => setStatus(`趋势加载失败：${err.message}`, true)));
  els.searchInput.addEventListener('input', () => render(rawRows));
}

(async function init() {
  wireEvents();
  try {
    await reloadAll();
  } catch (err) {
    setStatus(`初始化失败：${err.message}`, true);
  }
})();
