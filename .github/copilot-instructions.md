# SGTool - SketchUp Extension with Gemini AI Integration

## Project Overview

SGTool is a SketchUp 2026 extension that integrates Google's Gemini AI API to analyze and generate architectural views. The extension captures screenshots from SketchUp and supports both AI-powered analysis and image-to-image generation workflows.

**Architecture**: Ruby-based SketchUp plugin with four core modules:
- `SGTool.rb` - Extension registration and entry point (loads `loader.rb`)
- `SGTool::loader.rb` - Robust module loader with error handling and Thai language support
- `SGTool::Main` (main.rb) - UI creation and sophisticated image capture pipeline
- `SGTool::GeminiClient` (gemini_client.rb) - Gemini API integration with model detection
- `SGTool::Settings` (settings.rb) - HTML dialog-based settings management

## Critical Development Patterns

### Extension Loading Pattern
SGTool uses a three-stage loading pattern for robustness:
1. `SGTool.rb` registers extension with `SketchupExtension.new` pointing to `loader.rb`
2. `loader.rb` safely loads core modules with comprehensive error handling and Thai language fallbacks
3. Individual modules (`settings`, `gemini_client`, `main`) are loaded via `Sketchup.require`
- Always use `unless file_loaded?(__FILE__)` guards in registration file
- The loader pattern provides graceful error messages if any module fails to load
- Error messages display both in console (`puts`) and UI (`messagebox`) in Thai

### Settings Persistence
Settings are stored using SketchUp's registry-backed preferences:
```ruby
Sketchup.read_default('SGTool', key, default_value)
Sketchup.write_default('SGTool', key, value)
```
All settings use the namespace `'SGTool'`. See `Settings::DEFAULTS` for configuration schema.

### API Integration & Image Handling
The Gemini API client supports both analysis and image generation:
- **Image Analysis**: Standard `generate_content` with text extraction from `candidates[0].content.parts[0].text`
- **Image Generation**: Uses image-to-image models (detected via `image_model?()` helper)
- **MIME Detection**: Automatic MIME type detection via binary header analysis (`mime_type_for_path`)
- **Robust Image Capture**: Multiple format fallbacks (JPG/PNG) with quality compression options
- **Model Management**: Dynamic model detection from API with grouped categorization in UI
- **Error Handling**: Multi-language error messages with graceful fallbacks

## File Structure

```
SGTool.rb              # Extension registration (loads loader.rb)
SGTool.rbz             # Packaged extension (ZIP with .rbz extension)
SGTool/
  loader.rb            # Robust module loader with error handling
  main.rb              # UI initialization + advanced image capture
  gemini_client.rb     # Gemini API client with model detection
  settings.rb          # HTML dialog-based settings
  icons/               # Multiple format icons (PNG + SVG)
    icon.png, icon16.png, icon24.png, logo.svg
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
The extension has sophisticated image capture with multiple fallback mechanisms:
```ruby
# Capture with format and quality fallbacks
candidates = []
candidates << [preferred_ext, temp_path]       # Try preferred format first
alt_ext = (preferred_ext == 'jpg') ? 'png' : 'jpg'
candidates << [alt_ext, alt_path]              # Fallback to alternate format

candidates.each do |ext, path|
  if mode == 'generate'
    compression = (ext == 'jpg') ? 0.9 : nil
    ok = self.try_write_image(view, path, export_width, export_height, true, compression)
  else
    ok = self.try_write_image(view, path, export_width, export_height, true)
  end
  if ok && file_ok?(path)  # file_ok? checks size > 8KB
    success = true
    break
  end
end
```
- **Quality Check**: `file_ok?()` validates files are > 8KB to catch failed captures
- **Re-encoding Fallback**: Uses `Sketchup::ImageRep` for format conversion if direct export fails
- **Debug Copies**: Saves `sgtool_last_capture.ext` in TEMP for troubleshooting
- **Mode-Specific Sizes**: 1024x768 for generation, 1920x1080 for analysis

### Modern UI Patterns with HTML Dialogs
SGTool uses `UI::HtmlDialog` extensively with sophisticated styling:
```ruby
dialog = UI::HtmlDialog.new({
  :dialog_title => "Title",
  :preferences_key => "com.sarengroup.sgtool.unique_key",
  :scrollable => true,
  :resizable => true,
  :width => 860, :height => 620,
  :style => UI::HtmlDialog::STYLE_DIALOG
})
```
- **Dark Theme**: Consistent dark blue theme with gradient backgrounds
- **Responsive Layout**: CSS Grid layouts that adapt to dialog resizing
- **Preview Integration**: Real-time image preview with Base64 data URIs
- **Model Grouping**: Optgroup-based model selection with grouped categories
- **Async Operations**: JavaScript callbacks for long-running API calls

### Error Display Pattern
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
**Current state**: Extension is fully functional with complete image capture pipeline and HTML dialog-based UI - no longer "Hello World" placeholder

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
