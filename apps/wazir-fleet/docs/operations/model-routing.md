# Operations Runbook: Evidence-Driven Model Routing

`EvidenceDrivenRoutingEngine` ranks `(modelID, hostID)` pairs using historical `RoutingEvidenceSample` metrics:

$$\text{score} = w_q \cdot \text{successRate} + w_l \cdot (1 - \text{latencyPenalty}) + w_c \cdot (1 - \text{costPenalty})$$

## Hard Filters Applied Before Scoring

- Host must be in `FleetPolicyConstraints.availableHostIDs`
- Model must be in `FleetPolicyConstraints.availableModelIDs`
- Host free memory must satisfy `modelRequiredMemoryGB`
- Cloud models are excluded when `offline_air_gapped` or `allowCloudModels == false`
