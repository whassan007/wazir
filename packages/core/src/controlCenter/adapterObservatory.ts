import fs from 'fs';
import path from 'path';
import { promisify } from 'util';

const readdir = promisify(fs.readdir);
const stat = promisify(fs.stat);

export type AdapterState = 'active_dynamic' | 'installed_inactive' | 'merged_weights';

export interface DiscoveredAdapter {
  id: string;
  name: string;
  baseModel: string;
  format: 'lora' | 'qlora' | 'mlx_lora' | 'gguf_lora' | 'merged';
  state: AdapterState;
  machineId: string;
  runtime: string;
  rank?: number;
  alpha?: number;
  memoryOverheadMB?: number;
  path?: string;
}

export class AdapterObservatoryService {
  async discoverLocalAdapters(machineId: string): Promise<DiscoveredAdapter[]> {
    const adapters: DiscoveredAdapter[] = [];
    
    // Scan Hugging Face hub cache
    const hfHubPath = path.join(process.env.HOME || '~', '.cache/huggingface/hub');
    if (fs.existsSync(hfHubPath)) {
      await this.scanDirectoryForAdapters(hfHubPath, machineId, 'huggingface', adapters);
    }
    
    // Scan LM Studio models
    const lmStudioPath = path.join(process.env.HOME || '~', '.lmstudio/models');
    if (fs.existsSync(lmStudioPath)) {
      await this.scanDirectoryForAdapters(lmStudioPath, machineId, 'lmstudio', adapters);
    }
    
    // Scan Ollama models
    const ollamaPath = path.join(process.env.HOME || '~', '.ollama/models');
    if (fs.existsSync(ollamaPath)) {
      await this.scanDirectoryForAdapters(ollamaPath, machineId, 'ollama', adapters);
    }
    
    return adapters;
  }

  private async scanDirectoryForAdapters(
    rootDir: string,
    machineId: string,
    runtime: string,
    adapters: DiscoveredAdapter[]
  ): Promise<void> {
    try {
      const items = await readdir(rootDir);
      
      for (const item of items) {
        const itemPath = path.join(rootDir, item);
        const itemStat = await stat(itemPath);
        
        if (itemStat.isDirectory()) {
          // Check for adapter files
          const adapterConfigPath = path.join(itemPath, 'adapter_config.json');
          const adaptersSafetensorsPath = path.join(itemPath, 'adapters.safetensors');
          
          if (fs.existsSync(adapterConfigPath) && fs.existsSync(adaptersSafetensorsPath)) {
            try {
              const configContent = fs.readFileSync(adapterConfigPath, 'utf-8');
              const config = JSON.parse(configContent);
              
              const adapter: DiscoveredAdapter = {
                id: item,
                name: item,
                baseModel: config.base_model_name || 'unknown',
                format: this.determineAdapterFormat(itemPath),
                state: 'installed_inactive',
                machineId,
                runtime,
                rank: config.r,
                alpha: config.alpha,
                path: itemPath
              };
              
              adapters.push(adapter);
            } catch (e) {
              // Skip invalid configs
              continue;
            }
          }
        }
      }
    } catch (e) {
      // Silently ignore errors during directory scanning
    }
  }

  private determineAdapterFormat(modelPath: string): 'lora' | 'qlora' | 'mlx_lora' | 'gguf_lora' | 'merged' {
    const files = fs.readdirSync(modelPath);
    
    if (files.includes('adapter_config.json') && files.includes('adapters.safetensors')) {
      // Check for specific format indicators
      if (files.some(f => f.endsWith('.gguf'))) {
        return 'gguf_lora';
      }
      
      if (files.some(f => f.includes('mlx'))) {
        return 'mlx_lora';
      }
      
      if (files.some(f => f.includes('adapter_model.bin') || f.includes('adapter_model.safetensors'))) {
        return 'lora';
      }
      
      return 'lora';
    }
    
    // Check for merged model indicators
    if (files.some(f => f.includes('merged') && (f.endsWith('.bin') || f.endsWith('.safetensors')))) {
      return 'merged';
    }
    
    return 'lora';
  }

  async discoverVllmAdapters(machineId: string, baseUrl: string): Promise<DiscoveredAdapter[]> {
    const adapters: DiscoveredAdapter[] = [];
    
    try {
      const response = await fetch(`${baseUrl}/v1/models`);
      if (response.ok) {
        const data = (await response.json()) as any;
        
        for (const model of data.data || []) {
          if (model.parent) {
            // Extract base model name from parent field
            const baseModel = model.parent.split('/').pop() || model.parent;
            
            const adapter: DiscoveredAdapter = {
              id: model.id,
              name: model.id,
              baseModel,
              format: 'lora',
              state: 'active_dynamic',
              machineId,
              runtime: 'vLLM'
            };
            
            adapters.push(adapter);
          }
        }
      }
    } catch (e) {
      // Silently ignore errors
    }
    
    return adapters;
  }

  async runBaseVsAdapterBenchmark(
    params: { endpointUrl: string; baseModel: string; adapterModel: string; prompt: string }
  ): Promise<{
    baseLatencyMs: number;
    adapterLatencyMs: number;
    baseOutput: string;
    adapterOutput: string;
    recommended: boolean;
  }> {
    const { endpointUrl, baseModel, adapterModel, prompt } = params;
    
    // Run base model benchmark
    const baseStart = Date.now();
    const baseResponse = await fetch(`${endpointUrl}/v1/completions`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        model: baseModel,
        prompt,
        max_tokens: 100,
        temperature: 0.7
      })
    });
    
    const baseLatencyMs = Date.now() - baseStart;
    const baseOutput = (await baseResponse.json()) as any;
    
    // Run adapter model benchmark
    const adapterStart = Date.now();
    const adapterResponse = await fetch(`${endpointUrl}/v1/completions`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        model: adapterModel,
        prompt,
        max_tokens: 100,
        temperature: 0.7
      })
    });
    
    const adapterLatencyMs = Date.now() - adapterStart;
    const adapterOutput = (await adapterResponse.json()) as any;
    
    // Determine recommendation based on latency and output quality
    const recommended = adapterLatencyMs < baseLatencyMs * 0.9; // Adapter is faster by 10%
    
    return {
      baseLatencyMs,
      adapterLatencyMs,
      baseOutput: JSON.stringify(baseOutput),
      adapterOutput: JSON.stringify(adapterOutput),
      recommended
    };
  }
}
