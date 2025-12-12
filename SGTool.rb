module SGTool
  module Extension
    # Define extension info
    NAME = 'SGTool'
    VERSION = '1.0.0'
    CREATOR = 'Sarengroup'
    COPYRIGHT = '2025'
    DESCRIPTION = 'A custom tool for SketchUp 2026'

    # Load the extension
    unless file_loaded?(__FILE__)
      ex = SketchupExtension.new(NAME, 'SGTool/main')
      ex.description = DESCRIPTION
      ex.version = VERSION
      ex.copyright = COPYRIGHT
      ex.creator = CREATOR
      Sketchup.register_extension(ex, true)
      file_loaded(__FILE__)
    end
  end
end
