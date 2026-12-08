# frozen_string_literal: true

require 'stringio'

module ArvelaBIM
  module Binary
    MAX_BYTES = 512 * 1024 * 1024
    MAX_ITEMS = 5_000_000
    MAGIC = 'TBEB'.b

    module_function

    def string(value)
      bytes = value.to_s.encode('UTF-8').b
      bytes = bytes.byteslice(0, 65_535) if bytes.bytesize > 65_535
      [bytes.bytesize].pack('v') + bytes
    end

    def metadata(values)
      values = values.to_a.first(65_535)
      [values.length].pack('v') + values.map { |k, v| string(k) + string(v) }.join
    end

    def float_array(values)
      values ||= []
      raise ArgumentError, 'Too many vertices' if values.length > MAX_ITEMS
      [values.length].pack('V') + values.pack('e*')
    end

    def int_array(values)
      values ||= []
      raise ArgumentError, 'Too many indices' if values.length > MAX_ITEMS
      [values.length].pack('V') + values.pack('l<*')
    end

    def chunk(tag, payload)
      tag.b + [0, 1, payload.bytesize].pack('vvQ<') + payload
    end

    def encode(project)
      bytes = MAGIC + [2, 0, 0].pack('VVV')
      name = project.fetch(:name, 'SketchUp Project')
      bytes << chunk('META', string(name) + [1].pack('q<'))
      levels = project.fetch(:levels, [])
      unless levels.empty?
        body = [levels.length].pack('V')
        levels.each do |level|
          body << [level[:id]].pack('q<') << string(level[:name])
          body << [level[:elevation].to_f, 3.0].pack('E2') << [1].pack('C')
        end
        bytes << chunk('LEVL', body)
      end
      elements = project.fetch(:elements, [])
      unless elements.empty?
        body = [elements.length].pack('V')
        elements.each do |element|
          body << [element[:id]].pack('q<') << [element.fetch(:kind, 10)].pack('v')
          body << string(element[:name])
          body << [element.fetch(:revision, 0)].pack('V') << [element.fetch(:level_id, 0)].pack('q<')
          body << %i[pos_x pos_y pos_z width depth height].map { |key| element.fetch(key, 0).to_f }.pack('E6')
          body << float_array(element[:vertices]) << int_array(element[:indices])
          body << metadata(element.fetch(:metadata, {}))
        end
        bytes << chunk('INST', body)
      end
      bytes << chunk('END!', ''.b)
      raise ArgumentError, 'Project exceeds 512 MB' if bytes.bytesize > MAX_BYTES
      bytes
    end

    class Reader
      def initialize(bytes)
        raise ArgumentError, 'Project exceeds 512 MB' if bytes.bytesize > MAX_BYTES
        @io = StringIO.new(bytes.b)
      end

      def read(size)
        raise EOFError, 'Unexpected end of TBEB file' if size.negative? || size > @io.size - @io.pos
        @io.read(size)
      end

      def u8; read(1).unpack1('C'); end
      def u16; read(2).unpack1('v'); end
      def u32; read(4).unpack1('V'); end
      def u64; read(8).unpack1('Q<'); end
      def i64; read(8).unpack1('q<'); end
      def f64; read(8).unpack1('E'); end

      def count
        value = u32
        raise ArgumentError, 'Invalid TBEB item count' if value > MAX_ITEMS
        value
      end

      def string
        read(u16).force_encoding('UTF-8').scrub
      end

      def floats
        n = count
        read(n * 4).unpack('e*')
      end

      def ints
        n = count
        read(n * 4).unpack('l<*')
      end

      def metadata
        result = {}
        u16.times { result[string] = string }
        result
      end

      def element(symbol_instance = false)
        e = { id: i64, kind: u16, name: string, revision: u32, level_id: i64 }
        e[:pos_x], e[:pos_y], e[:pos_z], e[:width], e[:depth], e[:height] = Array.new(6) { f64 }
        if symbol_instance
          e[:symbol_id] = u32
          e[:transform] = read(48).unpack('e*')
        else
          e[:vertices] = floats
          e[:indices] = ints
        end
        e[:metadata] = metadata
        e
      end

      def decode
        raise ArgumentError, 'Not a TBEB file' unless read(4) == MAGIC
        version = u32
        raise ArgumentError, "Unsupported TBEB version #{version}" unless [1, 2].include?(version)
        u32 # flags
        project = { name: '', levels: [], elements: [], symbols: [], instances: [] }
        if version == 1
          project[:name] = string
          count.times { project[:levels] << { id: i64, name: string, elevation: f64 } }
          count.times { project[:elements] << element }
          return project
        end
        u32 # reserved
        until @io.eof?
          raise EOFError, 'Incomplete TBEB chunk header' if @io.size - @io.pos < 16
          tag = read(4)
          u16 # flags
          u16 # version
          size = u64
          finish = @io.pos + size
          raise ArgumentError, 'Invalid TBEB chunk length' if finish > @io.size
          case tag
          when 'META'
            project[:name] = string
          when 'LEVL'
            count.times do
              level = { id: i64, name: string, elevation: f64 }
              f64 # default wall height
              u8 # story flag
              project[:levels] << level
            end
          when 'SYMB'
            count.times { project[:symbols] << { id: u32, vertices: floats, indices: ints } }
          when 'INST'
            count.times { project[:elements] << element }
          when 'SINS'
            count.times { project[:instances] << element(true) }
          when 'END!'
            break
          end
          raise ArgumentError, 'TBEB chunk overrun' if @io.pos > finish
          @io.pos = finish
        end
        symbols = project[:symbols].to_h { |s| [s[:id], s] }
        project[:instances].each do |instance|
          symbol = symbols[instance[:symbol_id]]
          next unless symbol
          m = instance[:transform]
          vertices = symbol[:vertices].each_slice(3).flat_map do |x, y, z|
            [m[0] * x + m[1] * y + m[2] * z + m[3],
             m[4] * x + m[5] * y + m[6] * z + m[7],
             m[8] * x + m[9] * y + m[10] * z + m[11]]
          end
          project[:elements] << instance.merge(vertices: vertices, indices: symbol[:indices])
        end
        project
      end
    end

    def decode(bytes)
      Reader.new(bytes).decode
    end
  end
end
