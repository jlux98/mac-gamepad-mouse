# Toggle Stick Functionality Feature

## Overview

This feature allows you to assign a regular button (face buttons, shoulder buttons, D-pad, or triggers) to toggle the analog stick functionality while the button is held down.

**Example Use Cases:**
- Assign a button to toggle between pointer movement and scrolling
- Use a modifier button to quickly switch stick modes without changing your mapping configuration
- Enable temporary stick mode switching during gameplay or productivity tasks

## How It Works

### New Button Actions

Two new controller actions have been added:

1. **Toggle left stick** - While held, swaps the left analog stick between its assigned mode and the opposite mode
2. **Toggle right stick** - While held, swaps the right analog stick between its assigned mode and the opposite mode

### Behavior

When you hold a button assigned to a toggle action:
- If the stick is set to **Move pointer**, it will **Scroll** instead
- If the stick is set to **Scroll**, it will **Move pointer** instead  
- If the stick is set to **None**, it remains **None** (no effect)

The toggle is **only active while the button is held down**. When you release the button, the stick returns to its normal assigned behavior.

### Example Configuration

If you want to toggle the left stick between pointer movement and scrolling using the right shoulder button:

```yaml
buttonMappings:
  Right shoulder: Toggle left stick
stickMappings:
  Left stick: Move pointer  # Will switch to Scroll when right shoulder is held
  Right stick: Scroll
```

## Technical Details

### Implementation

The feature is implemented in [InputEngine.swift](/Users/johanneslux/git/mac-gamepad-mouse/GamepadMouse/InputEngine.swift):

- **New enum cases**: `toggleLeftStick` and `toggleRightStick` added to `ControllerAction`
- **State tracking**: `toggledSticks` Set tracks which sticks are currently toggled each frame
- **Helper methods**:
  - `updateToggledSticks(activeActions:)` - Updates the set of toggled sticks based on pressed buttons
  - `getEffectiveStickAction(for:)` - Returns the actual stick action considering any active toggles

The toggle state is recalculated every frame based on which buttons are currently pressed, ensuring responsive and reliable behavior.

### No Configuration Changes Required

The feature is backward compatible. Existing configuration files continue to work without modification. The toggle actions are simply new options when assigning button mappings.

## Usage

1. Open the GamepadMouse configuration UI
2. Select a button you want to use as a toggle modifier (e.g., right shoulder)
3. Assign it to either "Toggle left stick" or "Toggle right stick"
4. Save your configuration
5. Hold down the assigned button while moving the stick to see the toggle in action

## Notes

- Multiple toggle buttons can be active simultaneously (affects independent sticks)
- The toggle state is cleared immediately when the button is released
- Toggle actions work with both analog sticks
- No additional input latency is introduced by the toggle system
