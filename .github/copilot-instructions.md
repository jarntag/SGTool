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
Compress-Archive -Path SGTool.rb,SGTool -DestinationPath SGTool.rbz -Force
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

## Important Conventions

- All modules are namespaced under `SGTool::`
- Icon paths use `File.join(File.dirname(__FILE__), 'icons', filename)`
- SketchUp 2016+ supports vector icons (SVG) via `cmd.vector_icon`
- Error messages returned as strings (displayed in UI.messagebox or returned to caller)
- API key stored in SketchUp preferences (not in code/files)
