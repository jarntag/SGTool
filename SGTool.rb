require 'sketchup.rb'
require 'extensions.rb'

module SGTool
  # Define extension info
  NAME = 'SGTool'
  VERSION = '1.1.0'
  CREATOR = 'Sarengroup'
  COPYRIGHT = '2025'
  DESCRIPTION = 'A custom tool for SketchUp 2026'

  # Register the extension
  loader_path = File.join(File.dirname(__FILE__), 'SGTool', 'loader.rb')
  icon_path = File.join(File.dirname(__FILE__), 'SGTool', 'icons', 'icon.png')
  
  unless file_loaded?(__FILE__)
    ex = SketchupExtension.new(NAME, loader_path)
    ex.description = DESCRIPTION
    ex.version = VERSION
    ex.copyright = COPYRIGHT
    ex.creator = CREATOR

    Sketchup.register_extension(ex, true)
    file_loaded(__FILE__)
  end
end
