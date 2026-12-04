# Fleet Intelligence Design System

## Color Palette

### Dark Palette
- Primary: #007AFF (Apple Blue)
- Secondary: #0A0A0A (Dark Background)
- Tertiary: #1A1A1A (Mid Dark)
- Accent: #FF6B35 (Orange Accent)
- Text: #FFFFFF (White Text)
- Subtle: #6E6E6E (Gray Subtle)

### Light Palette
- Primary: #007AFF (Apple Blue)
- Secondary: #FFFFFF (White Background)
- Tertiary: #F5F5F5 (Light Gray Background)
- Accent: #FF6B35 (Orange Accent)
- Text: #000000 (Black Text)
- Subtle: #CCCCCC (Gray Subtle)

## Shell Layout

### 1. Command Bar
- Positioned at top of viewport
- Contains global actions and navigation
- Responsive to screen size changes

### 2. Rail
- Fixed width sidebar (240px)
- Contains 15 items for navigation and actions
- Scrollable content area

### 3. Interactive Canvas
- Main content area
- Responsive to screen size
- Supports various content types

### 4. Inspector Drawer
- Right-aligned panel
- Collapsible and resizable
- Contains detailed properties and properties

### 5. Timeline Bar
- Bottom-aligned bar
- Contains timeline controls and timeline view
- Responsive to screen size

## Keyboard Navigation

### Cmd+K Command Palette
- Triggered via Cmd+K keyboard shortcut
- Displays all available commands
- Filterable search interface
- Keyboard navigation within palette

## Accessibility

### Reduced Motion Support
- CSS `prefers-reduced-motion` media query
- Animations and transitions disabled
- Smooth transitions replaced with instant transitions
- Transitions preserved for accessibility purposes
