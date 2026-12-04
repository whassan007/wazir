export async function renderWorkflowStudioView(container, ctx) {
  const response = await fetch('/api/v1/control-center/studio/templates');
  const templates = await response.json();
  const templateNames = Object.keys(templates);

  const templateSelector = document.createElement('select');
  templateSelector.id = 'template-selector';
  templateSelector.className = 'template-selector';

  const defaultOption = document.createElement('option');
  defaultOption.value = '';
  defaultOption.textContent = 'Select a template';
  templateSelector.appendChild(defaultOption);

  templateNames.forEach(name => {
    const option = document.createElement('option');
    option.value = name;
    option.textContent = name;
    templateSelector.appendChild(option);
  });

  const studioContainer = document.createElement('div');
  studioContainer.className = 'studio-container';

  const nodeCard = document.createElement('div');
  nodeCard.className = 'studio-node';
  nodeCard.textContent = 'Node';
  nodeCard.setAttribute('draggable', true);

  const addNodeButton = document.createElement('button');
  addNodeButton.textContent = 'Add Node';
  addNodeButton.className = 'add-node-button';

  const validateButton = document.createElement('button');
  validateButton.textContent = 'Validate DAG';
  validateButton.className = 'validate-button';

  const validationResult = document.createElement('div');
  validationResult.id = 'validation-result';

  studioContainer.appendChild(nodeCard);
  studioContainer.appendChild(addNodeButton);
  studioContainer.appendChild(validateButton);
  studioContainer.appendChild(validationResult);

  container.appendChild(templateSelector);
  container.appendChild(studioContainer);

  addNodeButton.addEventListener('click', () => {
    const newNode = document.createElement('div');
    newNode.className = 'studio-node';
    newNode.textContent = 'Node';
    newNode.setAttribute('draggable', true);
    studioContainer.appendChild(newNode);
  });

  validateButton.addEventListener('click', async () => {
    const response = await fetch('/api/v1/control-center/studio/validate', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json'
      }
    });

    const result = await response.json();
    validationResult.innerHTML = `
      <p><strong>Valid:</strong> ${result.valid}</p>
      <p><strong>Topological Order:</strong> ${result.topologicalOrder.join(', ')}</p>
      <p><strong>Errors:</strong> ${result.errors.join(', ')}</p>
      <p><strong>Warnings:</strong> ${result.warnings.join(', ')}</p>
    `;
  });
}
