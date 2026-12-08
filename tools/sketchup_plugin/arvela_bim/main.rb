# frozen_string_literal: true

require 'sketchup.rb'
require 'net/http'
require 'uri'
require 'zlib'
require 'stringio'
require 'json'
require_relative 'binary'

module ArvelaBIM
  module Connector
    METERS_PER_INCH = 0.0254
    INCHES_PER_METER = 1.0 / METERS_PER_INCH
    DICTIONARY = 'ArvelaBIM'
    KINDS = { 'wall' => 1, 'door' => 2, 'window' => 3, 'floor' => 4,
              'roof' => 5, 'column' => 6, 'beam' => 7, 'stair' => 8,
              'room' => 9, 'ceiling' => 11 }.freeze

    module_function

    def safe_name(model)
      value = model.title.to_s.strip
      value.empty? ? 'SketchUp Project' : value
    end

    def kind_for(entity)
      name = entity.respond_to?(:name) ? entity.name.to_s : ''
      tag = entity.respond_to?(:layer) ? entity.layer.name.to_s : ''
      text = "#{name} #{tag}".downcase
      KINDS.each { |word, kind| return kind if text.include?(word) }
      10
    end

    def visible?(entity)
      return false if entity.respond_to?(:hidden?) && entity.hidden?
      return false if entity.respond_to?(:layer) && entity.layer && !entity.layer.visible?
      true
    end

    def gather_faces(entities, transform, vertices, indices, colors, depth = 0)
      raise ArgumentError, 'Component nesting exceeds 64 levels' if depth > 64
      entities.each do |entity|
        next unless visible?(entity)
        case entity
        when Sketchup::Face
          mesh = entity.mesh
          base = vertices.length / 3
          (1..mesh.count_points).each do |i|
            point = mesh.point_at(i).transform(transform)
            vertices.concat([point.x * METERS_PER_INCH, point.y * METERS_PER_INCH,
                             point.z * METERS_PER_INCH])
          end
          mesh.polygons.each do |polygon|
            ids = polygon.map { |i| base + i.abs - 1 }
            (1...(ids.length - 1)).each { |j| indices.concat([ids[0], ids[j], ids[j + 1]]) }
          end
          color = entity.material&.color
          colors << format('#%02X%02X%02X', color.red, color.green, color.blue) if color
        when Sketchup::Group
          gather_faces(entity.entities, transform * entity.transformation,
                       vertices, indices, colors, depth + 1)
        when Sketchup::ComponentInstance
          gather_faces(entity.definition.entities, transform * entity.transformation,
                       vertices, indices, colors, depth + 1)
        end
      end
    end

    def make_record(entity, transform = Geom::Transformation.new)
      vertices = []
      indices = []
      colors = []
      if entity.is_a?(Sketchup::Face)
        gather_faces([entity], transform, vertices, indices, colors)
      elsif entity.is_a?(Sketchup::Group)
        gather_faces(entity.entities, transform * entity.transformation, vertices, indices, colors)
      elsif entity.is_a?(Sketchup::ComponentInstance)
        gather_faces(entity.definition.entities, transform * entity.transformation, vertices, indices, colors)
      end
      return nil if indices.empty?
      xs = vertices.each_slice(3).map(&:first)
      ys = vertices.each_slice(3).map { |v| v[1] }
      zs = vertices.each_slice(3).map { |v| v[2] }
      name = entity.respond_to?(:name) ? entity.name.to_s : ''
      name = entity.typename if name.empty?
      tag = entity.respond_to?(:layer) ? entity.layer.name.to_s : 'Untagged'
      saved_metadata = entity.get_attribute(DICTIONARY, 'metadata') if entity.respond_to?(:get_attribute)
      metadata = saved_metadata ? JSON.parse(saved_metadata) : {}
      metadata['source_app'] ||= 'SketchUp'
      metadata['sketchup_pid'] = entity.persistent_id.to_s
      metadata['category'] ||= tag
      metadata['arvela_type'] ||= 'sketchup_geometry'
      if saved_metadata && entity.respond_to?(:transformation)
        transform_axis_metadata(metadata, entity.transformation)
      end
      metadata['material_color'] = colors.first unless colors.empty?
      saved_id = entity.get_attribute(DICTIONARY, 'element_id') if entity.respond_to?(:get_attribute)
      saved_kind = entity.get_attribute(DICTIONARY, 'kind') if entity.respond_to?(:get_attribute)
      { id: saved_id ? Integer(saved_id) : entity.persistent_id,
        kind: saved_kind ? Integer(saved_kind) : kind_for(entity), name: name, revision: 0,
        level_id: 0, pos_x: (xs.min + xs.max) / 2.0, pos_y: (ys.min + ys.max) / 2.0,
        pos_z: 0.0, width: xs.max - xs.min, depth: ys.max - ys.min,
        height: zs.max - zs.min, vertices: vertices, indices: indices, metadata: metadata }
    end

    def transform_axis_metadata(metadata, transform)
      keys = %w[axis_start_x axis_start_y axis_end_x axis_end_y]
      return unless keys.all? { |key| metadata.key?(key) }
      [%w[axis_start_x axis_start_y axis_start_z],
       %w[axis_end_x axis_end_y axis_end_z]].each do |axis|
        point = Geom::Point3d.new(metadata[axis[0]].to_f * INCHES_PER_METER,
                                  metadata[axis[1]].to_f * INCHES_PER_METER,
                                  metadata.fetch(axis[2], '0').to_f * INCHES_PER_METER)
        moved = point.transform(transform)
        metadata[axis[0]] = (moved.x * METERS_PER_INCH).to_s
        metadata[axis[1]] = (moved.y * METERS_PER_INCH).to_s
        metadata[axis[2]] = (moved.z * METERS_PER_INCH).to_s
      end
    end

    def export_bytes(model = Sketchup.active_model)
      raise ArgumentError, 'Open a SketchUp model first' unless model
      records = []
      model.entities.each do |entity|
        next unless visible?(entity)
        next unless entity.is_a?(Sketchup::Face) || entity.is_a?(Sketchup::Group) ||
                    entity.is_a?(Sketchup::ComponentInstance)
        record = make_record(entity)
        records << record if record
      end
      raise ArgumentError, 'No visible 3D faces found in the model' if records.empty?
      Binary.encode(name: safe_name(model), levels: [{ id: 0, name: 'Level 0', elevation: 0.0 }],
                    elements: records)
    end

    def import_bytes(bytes, model = Sketchup.active_model)
      raise ArgumentError, 'Open a SketchUp model first' unless model
      project = Binary.decode(bytes)
      existing = {}
      model.entities.grep(Sketchup::Group).each do |group|
        key = group.get_attribute(DICTIONARY, 'element_id')
        existing[key.to_s] = group if key
      end
      level_map = project[:levels].to_h { |level| [level[:id], level[:elevation]] }
      created = updated = skipped = 0
      model.start_operation('Import Arvela BIM', true)
      begin
        project[:elements].each do |record|
          key = record[:id].to_s
          group = existing[key]
          if record[:metadata]['deleted'] == 'true'
            if group && group.valid?
              group.erase!
              existing.delete(key)
              updated += 1
            end
            next
          end
          verts = record[:vertices]
          inds = record[:indices]
          if verts.nil? || inds.nil? || verts.length % 3 != 0 || inds.length % 3 != 0 || inds.empty?
            skipped += 1
            next
          end
          mesh = Geom::PolygonMesh.new(verts.length / 3, inds.length / 3)
          offset_z = level_map.fetch(record[:level_id], 0.0)
          points = verts.each_slice(3).map do |x, y, z|
            Geom::Point3d.new(x * INCHES_PER_METER, y * INCHES_PER_METER,
                              (z + offset_z) * INCHES_PER_METER)
          end
          valid_faces = 0
          inds.each_slice(3) do |a, b, c|
            next unless [a, b, c].all? { |i| i.is_a?(Integer) && i >= 0 && i < points.length }
            next if a == b || b == c || a == c
            mesh.add_polygon(points[a], points[b], points[c])
            valid_faces += 1
          end
          if valid_faces.zero?
            skipped += 1
            next
          end
          if group && group.valid?
            group.entities.clear!
            group.transformation = Geom::Transformation.new
            updated += 1
          else
            group = model.entities.add_group
            existing[key] = group
            created += 1
          end
          group.entities.add_faces_from_mesh(mesh)
          group.name = record[:name].to_s
          group.set_attribute(DICTIONARY, 'element_id', key)
          group.set_attribute(DICTIONARY, 'source', project[:name])
          group.set_attribute(DICTIONARY, 'kind', record[:kind])
          group.set_attribute(DICTIONARY, 'metadata', JSON.generate(record[:metadata]))
          color_hex = record[:metadata]['material_color']
          if color_hex && color_hex.match?(/\A#[0-9a-fA-F]{6}\z/)
            group.material = Sketchup::Color.new(color_hex[1, 2].to_i(16),
                                                 color_hex[3, 2].to_i(16),
                                                 color_hex[5, 2].to_i(16))
          end
        end
        model.commit_operation
      rescue StandardError
        model.abort_operation
        raise
      end
      { created: created, updated: updated, skipped: skipped, name: project[:name] }
    end

    def connection_settings
      defaults = [Sketchup.read_default(DICTIONARY, 'ip', '192.168.8.100'),
                  Sketchup.read_default(DICTIONARY, 'port', '48888'), '']
      values = UI.inputbox(['Tablet IP address', 'Port', 'Device token (optional)'],
                           defaults, 'Arvela BIM Wi-Fi')
      return nil unless values
      ip = values[0].to_s.strip
      port = Integer(values[1])
      raise ArgumentError, 'Invalid IP address or port' unless ip.match?(/\A(?:\d{1,3}\.){3}\d{1,3}\z/) &&
                                                           ip.split('.').all? { |part| part.to_i <= 255 } &&
                                                           port.between?(1, 65_535)
      Sketchup.write_default(DICTIONARY, 'ip', ip)
      Sketchup.write_default(DICTIONARY, 'port', port.to_s)
      [ip, port, values[2].to_s.strip]
    end

    def request(ip, port, token, method, path, body = nil)
      uri = URI::HTTP.build(host: ip, port: port, path: path.split('?').first,
                            query: path.split('?', 2)[1])
      http = Net::HTTP.new(uri.host, uri.port)
      http.open_timeout = 8
      http.read_timeout = 120
      http.write_timeout = 120 if http.respond_to?(:write_timeout=)
      req = method == :post ? Net::HTTP::Post.new(uri) : Net::HTTP::Get.new(uri)
      req['X-Arvela-Token'] = token unless token.empty?
      if body
        req['Content-Type'] = 'application/octet-stream'
        req['Content-Encoding'] = 'gzip'
        req.body = body
      end
      response = nil
      result = ''.b
      http.request(req) do |incoming|
        response = incoming
        incoming.read_body do |part|
          raise 'Response exceeds 512 MB' if result.bytesize + part.bytesize > Binary::MAX_BYTES
          result << part
        end
      end
      raise "Tablet returned HTTP #{response.code}: #{result.byteslice(0, 200)}" unless response.is_a?(Net::HTTPSuccess)
      result
    end

    def gzip(bytes)
      stream = StringIO.new(''.b)
      writer = Zlib::GzipWriter.new(stream)
      writer.write(bytes)
      writer.close
      stream.string
    end

    def ungzip(bytes)
      return bytes unless bytes.start_with?("\x1f\x8b".b)
      Zlib::GzipReader.new(StringIO.new(bytes)).read(Binary::MAX_BYTES + 1).tap do |value|
        raise 'Decompressed project exceeds 512 MB' if value.bytesize > Binary::MAX_BYTES
      end
    end

    def guard
      yield
    rescue StandardError => e
      UI.messagebox("Arvela BIM error: #{e.message}")
      warn("Arvela BIM: #{e.full_message}")
    end

    def export_file
      guard do
        path = UI.savepanel('Export Arvela BIM', '', "#{safe_name(Sketchup.active_model)}.tbe.bin")
        if path
          File.binwrite(path, export_bytes)
          UI.messagebox("Project exported to #{path}")
        end
      end
    end

    def import_file
      guard do
        path = UI.openpanel('Import Arvela BIM', '', 'TBEB files|*.tbe.bin;*.bin||')
        if path
          raise 'Project exceeds 512 MB' if File.size(path) > Binary::MAX_BYTES
          result = import_bytes(ungzip(File.binread(path)))
          UI.messagebox("Imported #{result[:name]}: #{result[:created]} created, #{result[:updated]} updated, #{result[:skipped]} skipped.")
        end
      end
    end

    def push_wifi
      guard do
        settings = connection_settings
        if settings
          bytes = gzip(export_bytes)
          path = '/project?name=' + URI.encode_www_form_component(safe_name(Sketchup.active_model)) + '&format=binary'
          request(*settings, :post, path, bytes)
          UI.messagebox('Project sent to the tablet.')
        end
      end
    end

    def pull_wifi
      guard do
        settings = connection_settings
        if settings
          data = nil
          errors = []
          %w[/export/delta /export/binary /export/project].each do |path|
            begin
              data = request(*settings, :get, path)
              break
            rescue StandardError => e
              errors << e.message
            end
          end
          raise errors.last || 'No project available' unless data
          result = import_bytes(ungzip(data))
          UI.messagebox("Received #{result[:name]}: #{result[:created]} created, #{result[:updated]} updated, #{result[:skipped]} skipped.")
        end
      end
    end

    unless file_loaded?(__FILE__)
      menu = UI.menu('Extensions').add_submenu('Arvela BIM')
      menu.add_item('Export TBEB...') { export_file }
      menu.add_item('Import TBEB...') { import_file }
      menu.add_separator
      menu.add_item('Send to tablet (Wi-Fi)') { push_wifi }
      menu.add_item('Receive from tablet (Wi-Fi)') { pull_wifi }
      toolbar = UI::Toolbar.new('Arvela BIM')
      [['Send to tablet', :push_wifi], ['Receive from tablet', :pull_wifi]].each do |label, action|
        command = UI::Command.new(label) { send(action) }
        command.tooltip = label
        toolbar.add_item(command)
      end
      toolbar.show
      file_loaded(__FILE__)
    end
  end
end
