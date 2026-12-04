export type SupportedRuntimeKind = 'ollama' | 'lmstudio' | 'mlx' | 'vllm' | 'llamacpp' | 'openai_compatible' | 'deepseek' | 'gemini' | 'anthropic' | 'codex';

export interface RuntimeProbeResult {
  runtime: SupportedRuntimeKind;
  url: string;
  reachable: boolean;
  models: string[];
  loadedModels: string[];
  executingCount: number;
  queueDepth: number;
  kvCacheUsagePct?: number;
  latencyMs: number;
  error?: string;
}

async function probeRuntimeEndpoint(
  runtime: SupportedRuntimeKind,
  url: string,
  apiKey?: string,
  timeoutMs = 4000
): Promise<RuntimeProbeResult> {
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), timeoutMs);
  
  const startTime = Date.now();
  try {
    
    // Common headers
    const headers: Record<string, string> = {
      'Content-Type': 'application/json'
    };
    
    if (apiKey && ['lmstudio', 'mlx', 'openai_compatible', 'deepseek', 'gemini', 'anthropic', 'codex'].includes(runtime)) {
      headers['Authorization'] = `Bearer ${apiKey}`;
    }
    
    let models: string[] = [];
    let loadedModels: string[] = [];
    let executingCount = 0;
    let queueDepth = 0;
    let kvCacheUsagePct: number | undefined = undefined;
    
    // Probe based on runtime type
    if (runtime === 'ollama') {
      // Get models from /api/tags
      const tagsResponse = await fetch(`${url}/api/tags`, { 
        headers,
        signal: controller.signal
      });
      
      if (tagsResponse.ok) {
        const tagsData = (await tagsResponse.json()) as any;
        models = tagsData.models?.map((m: any) => m.name) || [];
      }
      
      // Get running processes from /api/ps
      const psResponse = await fetch(`${url}/api/ps`, { 
        headers,
        signal: controller.signal
      });
      
      if (psResponse.ok) {
        const psData = (await psResponse.json()) as any;
        loadedModels = psData.processes?.map((p: any) => p.model) || [];
        executingCount = psData.processes?.filter((p: any) => p.status === 'running').length || 0;
        queueDepth = psData.processes?.filter((p: any) => p.status === 'queued').length || 0;
      }
    } else if (runtime === 'vllm') {
      // Get models from /v1/models
      const modelsResponse = await fetch(`${url}/v1/models`, { 
        headers,
        signal: controller.signal
      });
      
      if (modelsResponse.ok) {
        const modelsData = (await modelsResponse.json()) as any;
        models = modelsData.data?.map((m: any) => m.id) || [];
      }
      
      // Get metrics from /metrics
      const metricsResponse = await fetch(`${url}/metrics`, { 
        headers,
        signal: controller.signal
      });
      
      if (metricsResponse.ok) {
        const metricsText = await metricsResponse.text();
        const lines = metricsText.split('\n');
        
        for (const line of lines) {
          if (line.startsWith('vllm:num_requests_running')) {
            executingCount = parseInt(line.split(' ')[1]) || 0;
          } else if (line.startsWith('vllm:num_requests_waiting')) {
            queueDepth = parseInt(line.split(' ')[1]) || 0;
          } else if (line.startsWith('vllm:gpu_cache_usage_perc')) {
            kvCacheUsagePct = parseFloat(line.split(' ')[1]) || 0;
          }
        }
      }
    } else if (runtime === 'llamacpp') {
      // Get models from /v1/models
      const modelsResponse = await fetch(`${url}/v1/models`, { 
        headers,
        signal: controller.signal
      });
      
      if (modelsResponse.ok) {
        const modelsData = (await modelsResponse.json()) as any;
        models = modelsData.data?.map((m: any) => m.id) || [];
      }
      
      // Get health from /health
      const healthResponse = await fetch(`${url}/health`, { 
        headers,
        signal: controller.signal
      });
      
      if (healthResponse.ok) {
        const healthData = (await healthResponse.json()) as any;
        loadedModels = healthData.models || [];
      }
    } else {
      // For lmstudio, mlx, openai_compatible, deepseek, gemini, anthropic, codex
      const modelsResponse = await fetch(`${url}/v1/models`, { 
        headers,
        signal: controller.signal
      });
      
      if (modelsResponse.ok) {
        const modelsData = (await modelsResponse.json()) as any;
        models = modelsData.data?.map((m: any) => m.id) || [];
      }
    }
    
    const latencyMs = Date.now() - startTime;
    
    return {
      runtime,
      url,
      reachable: true,
      models,
      loadedModels,
      executingCount,
      queueDepth,
      kvCacheUsagePct,
      latencyMs
    };
  } catch (error) {
    const latencyMs = Date.now() - startTime;
    return {
      runtime,
      url,
      reachable: false,
      models: [],
      loadedModels: [],
      executingCount: 0,
      queueDepth: 0,
      latencyMs,
      error: (error as Error).message
    };
  } finally {
    clearTimeout(timeoutId);
  }
}

export { probeRuntimeEndpoint };
