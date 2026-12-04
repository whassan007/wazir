export async function renderUniverseView(container, ctx) {
  const fleetResponse = await fetch('/api/v1/control-center/fleet');
  const topologyResponse = await fetch('/api/v1/control-center/topology?lens=physical');
  
  const [fleetData, topologyData] = await Promise.all([
    fleetResponse.json(),
    topologyResponse.json()
  ]);

  const svgNS = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(svgNS, "svg");
  svg.setAttribute("viewBox", "0 0 960 460");
  svg.setAttribute("width", "100%");
  svg.setAttribute("height", "100%");
  
  // Zoom/pan controls
  const controlsGroup = document.createElementNS(svgNS, "g");
  controlsGroup.setAttribute("transform", "translate(850, 20)");
  
  const plusBtn = document.createElementNS(svgNS, "rect");
  plusBtn.setAttribute("x", "0");
  plusBtn.setAttribute("y", "0");
  plusBtn.setAttribute("width", "30");
  plusBtn.setAttribute("height", "30");
  plusBtn.setAttribute("fill", "#3b82f6");
  plusBtn.setAttribute("rx", "4");
  
  const plusText = document.createElementNS(svgNS, "text");
  plusText.setAttribute("x", "15");
  plusText.setAttribute("y", "20");
  plusText.setAttribute("font-size", "20");
  plusText.setAttribute("text-anchor", "middle");
  plusText.setAttribute("fill", "white");
  plusText.textContent = "+";
  
  const minusBtn = document.createElementNS(svgNS, "rect");
  minusBtn.setAttribute("x", "40");
  minusBtn.setAttribute("y", "0");
  minusBtn.setAttribute("width", "30");
  minusBtn.setAttribute("height", "30");
  minusBtn.setAttribute("fill", "#3b82f6");
  minusBtn.setAttribute("rx", "4");
  
  const minusText = document.createElementNS(svgNS, "text");
  minusText.setAttribute("x", "55");
  minusText.setAttribute("y", "20");
  minusText.setAttribute("font-size", "20");
  minusText.setAttribute("text-anchor", "middle");
  minusText.setAttribute("fill", "white");
  minusText.textContent = "-";
  
  const resetBtn = document.createElementNS(svgNS, "rect");
  resetBtn.setAttribute("x", "80");
  resetBtn.setAttribute("y", "0");
  resetBtn.setAttribute("width", "30");
  resetBtn.setAttribute("height", "30");
  resetBtn.setAttribute("fill", "#3b82f6");
  resetBtn.setAttribute("rx", "4");
  
  const resetText = document.createElementNS(svgNS, "text");
  resetText.setAttribute("x", "95");
  resetText.setAttribute("y", "20");
  resetText.setAttribute("font-size", "12");
  resetText.setAttribute("text-anchor", "middle");
  resetText.setAttribute("fill", "white");
  resetText.textContent = "Reset";
  
  controlsGroup.appendChild(plusBtn);
  controlsGroup.appendChild(plusText);
  controlsGroup.appendChild(minusBtn);
  controlsGroup.appendChild(minusText);
  controlsGroup.appendChild(resetBtn);
  controlsGroup.appendChild(resetText);
  
  svg.appendChild(controlsGroup);

  // Add click handlers for controls
  plusBtn.addEventListener("click", () => {
    const currentTransform = svg.getAttribute("transform") || "scale(1)";
    const scale = parseFloat(currentTransform.match(/scale\(([^)]+)\)/)?.[1] || "1");
    svg.setAttribute("transform", `scale(${Math.min(scale * 1.2, 3)})`);
  });
  
  minusBtn.addEventListener("click", () => {
    const currentTransform = svg.getAttribute("transform") || "scale(1)";
    const scale = parseFloat(currentTransform.match(/scale\(([^)]+)\)/)?.[1] || "1");
    svg.setAttribute("transform", `scale(${Math.max(scale / 1.2, 0.5)})`);
  });
  
  resetBtn.addEventListener("click", () => {
    svg.setAttribute("transform", "scale(1)");
  });

  // Render machines
  const machineNodes = fleetData.nodes || [];
  const centerX = 480;
  const centerY = 230;
  const radius = 150;
  
  machineNodes.forEach((node, index) => {
    const angle = (index / machineNodes.length) * Math.PI * 2;
    const x = centerX + Math.cos(angle) * radius;
    const y = centerY + Math.sin(angle) * radius;
    
    // Node circle
    const nodeCircle = document.createElementNS(svgNS, "circle");
    nodeCircle.setAttribute("cx", x);
    nodeCircle.setAttribute("cy", y);
    nodeCircle.setAttribute("r", "20");
    nodeCircle.setAttribute("fill", "#1f2937");
    nodeCircle.setAttribute("stroke", "#4b5563");
    nodeCircle.setAttribute("stroke-width", "2");
    
    // Status ring
    const statusRing = document.createElementNS(svgNS, "circle");
    statusRing.setAttribute("cx", x);
    statusRing.setAttribute("cy", y);
    statusRing.setAttribute("r", "25");
    statusRing.setAttribute("fill", "none");
    statusRing.setAttribute("stroke-width", "4");
    
    if (node.status === 'online') {
      statusRing.setAttribute("stroke", "#22c55e");
    } else if (node.status === 'degraded') {
      statusRing.setAttribute("stroke", "#f59e0b");
    } else {
      statusRing.setAttribute("stroke", "#ef4444");
    }
    
    // Node name
    const nodeName = document.createElementNS(svgNS, "text");
    nodeName.setAttribute("x", x);
    nodeName.setAttribute("y", y - 30);
    nodeName.setAttribute("text-anchor", "middle");
    nodeName.setAttribute("font-size", "12");
    nodeName.setAttribute("fill", "#ffffff");
    nodeName.textContent = node.name;
    
    // RAM/VRAM
    const ramText = document.createElementNS(svgNS, "text");
    ramText.setAttribute("x", x);
    ramText.setAttribute("y", y + 10);
    ramText.setAttribute("text-anchor", "middle");
    ramText.setAttribute("font-size", "10");
    ramText.setAttribute("fill", "#9ca3af");
    ramText.textContent = `${node.ram}GB RAM`;
    
    // GPU Util
    const gpuText = document.createElementNS(svgNS, "text");
    gpuText.setAttribute("x", x);
    gpuText.setAttribute("y", y + 25);
    gpuText.setAttribute("text-anchor", "middle");
    gpuText.setAttribute("font-size", "10");
    gpuText.setAttribute("fill", "#9ca3af");
    gpuText.textContent = `${node.gpu_util}% GPU`;
    
    // Click handler
    const clickHandler = () => {
      ctx.setInspector(node.name || node.id, node);
    };
    
    nodeCircle.addEventListener("click", clickHandler);
    nodeName.addEventListener("click", clickHandler);
    ramText.addEventListener("click", clickHandler);
    gpuText.addEventListener("click", clickHandler);
    
    svg.appendChild(statusRing);
    svg.appendChild(nodeCircle);
    svg.appendChild(nodeName);
    svg.appendChild(ramText);
    svg.appendChild(gpuText);
  });

  // Render endpoints/models
  const endpoints = topologyData.endpoints || [];
  const models = topologyData.models || [];
  
  // Connect endpoints to machines
  endpoints.forEach(endpoint => {
    const sourceNode = machineNodes.find(n => n.id === endpoint.source_id);
    if (!sourceNode) return;
    
    const angle = (machineNodes.indexOf(sourceNode) / machineNodes.length) * Math.PI * 2;
    const x1 = centerX + Math.cos(angle) * radius;
    const y1 = centerY + Math.sin(angle) * radius;
    
    // Draw connection lines
    const line = document.createElementNS(svgNS, "line");
    line.setAttribute("x1", x1);
    line.setAttribute("y1", y1);
    line.setAttribute("x2", endpoint.x || 0);
    line.setAttribute("y2", endpoint.y || 0);
    line.setAttribute("stroke", "#9ca3af");
    line.setAttribute("stroke-width", "1");
    line.setAttribute("stroke-dasharray", "5,5");
    
    svg.appendChild(line);
  });
  
  // Connect models to machines
  models.forEach(model => {
    const sourceNode = machineNodes.find(n => n.id === model.source_id);
    if (!sourceNode) return;
    
    const angle = (machineNodes.indexOf(sourceNode) / machineNodes.length) * Math.PI * 2;
    const x1 = centerX + Math.cos(angle) * radius;
    const y1 = centerY + Math.sin(angle) * radius;
    
    // Draw connection lines
    const line = document.createElementNS(svgNS, "line");
    line.setAttribute("x1", x1);
    line.setAttribute("y1", y1);
    line.setAttribute("x2", model.x || 0);
    line.setAttribute("y2", model.y || 0);
    line.setAttribute("stroke", "#9ca3af");
    line.setAttribute("stroke-width", "1");
    line.setAttribute("stroke-dasharray", "5,5");
    
    svg.appendChild(line);
  });

  container.innerHTML = '';
  container.appendChild(svg);
}
