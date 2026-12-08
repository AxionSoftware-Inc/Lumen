require 'sketchup.rb'
require 'extensions.rb'

module ArvelaBIM
  unless defined?(EXTENSION)
    EXTENSION = SketchupExtension.new('Arvela BIM Connector', 'arvela_bim/main')
    EXTENSION.version = '1.0.0'
    EXTENSION.creator = 'Arvela BIM Systems'
    EXTENSION.description = 'TBEB model exchange and Wi-Fi synchronization with Arvela BIM.'
    Sketchup.register_extension(EXTENSION, true)
  end
end
