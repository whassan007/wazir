export const NVIDIA_STACK_POLICY = "adopted: dynamo, tensorrt-llm, model-optimizer, dcgm, nemoclaw-openshell, guardrails-optional; rejected: helix [competing control plane], evaluator [deprecated Dec 2026]; excludedLicenses: BSL-1.1";

export const NVIDIA_ADOPTED_COMPONENTS = new Set([
    "dynamo",
    "tensorrt-llm",
    "model-optimizer",
    "dcgm",
    "nemoclaw-openshell",
    "guardrails",
]);

export const NVIDIA_REJECTED_COMPONENTS = new Set([
    "helix",
    "evaluator",
]);

export function validateNvidiaStackSelection(component: string): { allowed: boolean; reason: string } {
    const normalized = component.trim().toLowerCase();
    if (NVIDIA_REJECTED_COMPONENTS.has(normalized)) {
        return {
            allowed: false,
            reason: normalized === "helix"
                ? "Rejected: Helix is a competing control plane"
                : "Rejected: NeMo Evaluator is deprecated December 2026",
        };
    }
    if (NVIDIA_ADOPTED_COMPONENTS.has(normalized)) {
        return { allowed: true, reason: "Adopted Apache-2.0/MIT/BSD-3 NVIDIA stack component" };
    }
    return { allowed: false, reason: `Unapproved NVIDIA component: ${component}` };
}

export async function fetchDcgmGpuMetrics(endpointUrl: string): Promise<any> {
    const response = await fetch(endpointUrl);
    if (!response.ok) {
        throw new Error(`Failed to fetch DCGM metrics. Status: ${response.status}`);
    }
    return response.json();
}

export async function buildDynamoTrtLlmRequest(model: string, prompt: string, endpointUrl: string): Promise<any> {
    const requestBody = {
        model: model,
        prompt: prompt,
        endpoint: endpointUrl,
        config: {
            temperature: 0.7,
            max_tokens: 2048,
        }
    };

    // Assuming the endpoint processes the request and returns a job ID or status
    const response = await fetch(endpointUrl, {
        method: "POST",
        headers: {
            "Content-Type": "application/json",
        },
        body: JSON.stringify(requestBody)
    });

    if (!response.ok) {
        const errorData = await response.json().catch(() => ({ message: "Unknown error" }));
        throw new Error(`Failed to build Dynamo/TRT-LLM request. Status: ${response.status}. Details: ${JSON.stringify(errorData)}`);
    }

    return response.json();
}
