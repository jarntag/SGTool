# SGTool - SketchUp Extension with Gemini AI Integration

## Project Overview

SGTool is a SketchUp 2026 extension that integrates Google's Gemini AI API to analyze architectural views. The extension captures screenshots from SketchUp and sends them to Gemini for AI-generated descriptions.

**Architecture**: Ruby-based SketchUp plugin with three core modules:
- `SGTool::Extension` (SGTool.rb) - Entry point and extension registration
- `SGTool::Main` (SGTool/main.rb) - UI creation (menu, toolbar)
- `SGTool::GeminiClient` (SGTool/gemini_client.rb) - Gemini API integration
- `SGTool::Settings` (SGTool/settings.rb) - User settings management

## Critical Development Patterns

### Extension Loading Pattern
SketchUp extensions use a two-file pattern to prevent double-loading:
- `SGTool.rb` registers the extension with `SketchupExtension.new` and loads `SGTool/main`
- Use `unless file_loaded?(__FILE__)` guards in both files
- Never modify the registration logic in `SGTool.rb` without understanding SketchUp's extension lifecycle
- `main.rb` executes `self.create_ui` at module level to initialize UI immediately on load

### Settings Persistence
Settings are stored using SketchUp's registry-backed preferences:
```ruby
Sketchup.read_default('SGTool', key, default_value)
Sketchup.write_default('SGTool', key, value)
```
All settings use the namespace `'SGTool'`. See `Settings::DEFAULTS` for configuration schema.

### API Integration
The Gemini API client (`GeminiClient.generate_content`) expects:
- Base64-encoded PNG images (from SketchUp's `write_image`)
- Structured JSON with `contents[].parts[]` format
- Error handling for network failures and API errors
- Response parsing: `candidates[0].content.parts[0].text`

## File Structure

```
SGTool.rb              # Extension registration (never loads twice)
SGTool.rbz             # Packaged extension (ZIP with .rbz extension)
SGTool/
  main.rb              # UI initialization (menu + toolbar)
  gemini_client.rb     # Gemini API client
  settings.rb          # Settings dialog and persistence
  icons/               # SVG icons for toolbar/menu
```

## Packaging & Distribution

**Important**: SketchUp extensions are distributed as `.rbz` files, which are ZIP archives containing:
- `SGTool.rb` at the root
- `SGTool/` folder with all module files

To create/update the `.rbz`:
```powershell
# Package the extension (from project root)
Compress-Archive -Path .\SGTool.rb, .\SGTool -DestinationPath .\SGTool.zip -Force
Rename-Item -Force .\SGTool.zip .\SGTool.rbz
```

Users install via: SketchUp → Window → Extension Manager → Install Extension → Select `.rbz`

## Key Dependencies

- **Ruby Standard Library**: `net/http`, `json`, `base64`
- **SketchUp API**: UI components (`UI::Command`, `UI::Toolbar`, `UI.menu`, `UI.inputbox`)
- **External API**: Google Gemini API (requires API key from Google AI Studio)

## Common Tasks

**Adding new menu items**: Add commands to `Main.create_ui` following the pattern with icon paths
**Modifying API behavior**: Edit `GeminiClient.generate_content` - maintain error handling structure
**Adding settings**: Update `Settings::DEFAULTS` hash and `show_dialog` prompts array
**Testing changes**: Reload extension in SketchUp via Ruby Console: `load 'SGTool.rb'`
**Package for distribution**: Run from project root: `Compress-Archive -Path SGTool.rb,SGTool -DestinationPath SGTool.rbz -Force`

### Capturing SketchUp Screenshots
To capture the current view and send to Gemini API:
```ruby
# Get active view and capture screenshot
view = Sketchup.active_model.active_view
temp_path = File.join(ENV['TEMP'], 'sgtool_screenshot.png')
view.write_image(temp_path, 1920, 1080)  # width, height in pixels

# Send to Gemini
api_key = Settings.get_api_key
model_name = Settings.get_model_name
prompt = Settings.get_prompt
result = GeminiClient.generate_content(api_key, model_name, prompt, temp_path)
```
Always use temp directory for screenshots and clean up after API call completes.

### Adding Settings to UI
To integrate the Settings dialog into the menu:
```ruby
# In Main.create_ui, add after other menu items:
settings_cmd = UI::Command.new('Settings') {
  Settings.show_dialog
}
settings_cmd.tooltip = "Configure SGTool Settings"
settings_cmd.status_bar_text = "Open settings dialog"
sub_menu.add_item(settings_cmd)
```
The `Settings.show_dialog` returns `true` if user saves, `false` if cancelled.

## Development & Testing

**No automated tests exist** - Testing requires SketchUp 2026 with the extension loaded
**Debugging**: Use `puts` statements or SketchUp's Ruby Console for output
**API testing without SketchUp**: Extract `GeminiClient.generate_content` logic to standalone Ruby script
**Current state**: `main.rb` contains "Hello World" placeholder - extend with actual Gemini integration commands

## Important Conventions

- All modules are namespaced under `SGTool::`
- Icon paths use `File.join(File.dirname(__FILE__), 'icons', filename)`
- SketchUp 2016+ supports vector icons (SVG) via `cmd.vector_icon`
- API key stored in SketchUp preferences (not in code/files)

### Error Display Pattern
**Two approaches for consistency**:

1. **Return error strings** - Use in functions called by other code:
   ```ruby
   def self.some_function
     return "Error: Something failed" if condition
     # continue processing
   end
   ```
   Caller decides how to display (typically `UI.messagebox(result)` if result starts with "Error:")

2. **Direct UI.messagebox** - Use in UI command handlers:
   ```ruby
   cmd = UI::Command.new('Do Something') {
     if api_key.empty?
       UI.messagebox("Please set API key in Settings first")
       return
     end
     # continue
   }
   ```

**Rule**: Functions in `GeminiClient` and `Settings` return error strings. Command blocks in `Main` display messages directly.
