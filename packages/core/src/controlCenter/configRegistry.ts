import crypto from 'node:crypto';

import type { ControlCenterStore } from './controlCenterStore.js';

export interface ControlCenterConfigVersion {
  configId: string;
  version: number;
  parentVersion?: number;
  projectId: string;
  authority: string;
  pattern: string;
  data: Record<string, unknown>;
  contentHash: string;
  status: 'draft' | 'canary' | 'active' | 'rolled_back';
  createdAt: string;
}

export interface ConfigDriftReport {
  configId: string;
  version: number;
  drifted: boolean;
  diffs: Array<{
    key: string;
    desired: unknown;
    observed: unknown;
  }>;
  checkedAt: string;
}

export class ConfigRegistryService {
  private versions: Map<string, ControlCenterConfigVersion[]> = new Map();
  private driftReports: Map<string, ConfigDriftReport> = new Map();

  constructor(private readonly store?: ControlCenterStore) {}

  saveVersion(version: ControlCenterConfigVersion): ControlCenterConfigVersion {
    if (!this.versions.has(version.configId)) {
      this.versions.set(version.configId, []);
    }
    
    const configVersions = this.versions.get(version.configId)!;
    const existingIdx = configVersions.findIndex((v) => v.version === version.version);
    if (existingIdx >= 0) {
      configVersions[existingIdx] = version;
    } else {
      configVersions.push(version);
    }
    
    // Sort versions by version number
    configVersions.sort((a, b) => a.version - b.version);

    this.store?.saveConfigVersion({
      config_id: version.configId,
      version: version.version,
      parent_version: version.parentVersion ?? null,
      project_id: version.projectId,
      authority: version.authority,
      pattern: version.pattern,
      data_json: JSON.stringify(version.data ?? {}),
      content_hash: version.contentHash,
      status: version.status,
      created_at: version.createdAt,
    });
    return version;
  }

  listVersions(configId: string): ControlCenterConfigVersion[] {
    if (this.store && !this.versions.has(configId)) {
      const rows = this.store.listConfigVersions(configId);
      if (rows.length > 0) {
        this.versions.set(
          configId,
          rows.map((r) => ({
            configId: r.config_id,
            version: r.version,
            parentVersion: r.parent_version ?? undefined,
            projectId: r.project_id,
            authority: r.authority,
            pattern: r.pattern,
            data: (() => {
              try {
                return JSON.parse(r.data_json) as Record<string, unknown>;
              } catch {
                return {};
              }
            })(),
            contentHash: r.content_hash,
            status: r.status as ControlCenterConfigVersion['status'],
            createdAt: r.created_at,
          })),
        );
      }
    }
    return this.versions.get(configId) || [];
  }

  getActive(configId: string): ControlCenterConfigVersion | null {
    const versions = this.versions.get(configId);
    if (!versions || versions.length === 0) return null;
    
    // Find the highest version with 'active' status
    const activeVersions = versions.filter(v => v.status === 'active');
    if (activeVersions.length === 0) return null;
    
    return activeVersions.sort((a, b) => b.version - a.version)[0];
  }

  cloneVersion(configId: string, version: number, newConfigId: string): ControlCenterConfigVersion {
    const versions = this.versions.get(configId);
    if (!versions) {
      throw new Error(`Config ${configId} not found`);
    }
    
    const sourceVersion = versions.find(v => v.version === version);
    if (!sourceVersion) {
      throw new Error(`Version ${version} not found for config ${configId}`);
    }
    
    const newVersion: ControlCenterConfigVersion = {
      ...sourceVersion,
      configId: newConfigId,
      version: this.getNextVersion(newConfigId),
      parentVersion: sourceVersion.version,
      createdAt: new Date().toISOString(),
      status: 'draft'
    };
    
    this.saveVersion(newVersion);
    return newVersion;
  }

  diffVersions(a: ControlCenterConfigVersion, b: ControlCenterConfigVersion): Array<{ key: string; desired: unknown; observed: unknown }> {
    const diffs: Array<{ key: string; desired: unknown; observed: unknown }> = [];
    
    // Compare all keys in both objects
    const allKeys = new Set([
      ...Object.keys(a.data),
      ...Object.keys(b.data)
    ]);
    
    for (const key of allKeys) {
      const desired = a.data[key];
      const observed = b.data[key];
      
      if (desired !== observed) {
        diffs.push({
          key,
          desired,
          observed
        });
      }
    }
    
    return diffs;
  }

  promoteCanary(configId: string, version: number): void {
    const versions = this.versions.get(configId);
    if (!versions) {
      throw new Error(`Config ${configId} not found`);
    }
    
    const targetVersion = versions.find(v => v.version === version);
    if (!targetVersion) {
      throw new Error(`Version ${version} not found for config ${configId}`);
    }
    
    // Update status to active
    targetVersion.status = 'active';
    
    // Rollback any other active versions
    for (const v of versions) {
      if (v.version !== version && v.status === 'active') {
        v.status = 'rolled_back';
      }
    }
  }

  rollback(configId: string): void {
    const versions = this.versions.get(configId);
    if (!versions || versions.length < 2) return;
    
    // Find the most recent active version
    const activeVersion = versions
      .filter(v => v.status === 'active')
      .sort((a, b) => b.version - a.version)[0];
    
    if (activeVersion) {
      // Mark it as rolled back
      activeVersion.status = 'rolled_back';
      
      // Find the previous version to promote
      const previousVersion = versions
        .filter(v => v.version < activeVersion.version && v.status !== 'rolled_back')
        .sort((a, b) => b.version - a.version)[0];
      
      if (previousVersion) {
        previousVersion.status = 'active';
      }
    }
  }

  detectDrift(configId: string, observed: Record<string, unknown>): ConfigDriftReport {
    const activeVersion = this.getActive(configId);
    
    if (!activeVersion) {
      throw new Error(`No active version found for config ${configId}`);
    }
    
    const diffs = this.diffVersions(activeVersion, {
      ...activeVersion,
      data: observed
    });
    
    const report: ConfigDriftReport = {
      configId,
      version: activeVersion.version,
      drifted: diffs.length > 0,
      diffs,
      checkedAt: new Date().toISOString()
    };
    
    this.driftReports.set(`${configId}-${activeVersion.version}`, report);
    return report;
  }

  private getNextVersion(configId: string): number {
    const versions = this.versions.get(configId) || [];
    if (versions.length === 0) return 1;
    
    return Math.max(...versions.map(v => v.version)) + 1;
  }
}
