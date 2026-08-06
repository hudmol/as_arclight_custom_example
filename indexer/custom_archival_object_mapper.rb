require_relative '../../as_arclight/indexer/lib/mappers/arclight_mapper'

class CustomArchivalObjectMapper < Arclight::ArchivalObjectMapper

  def map
    # Normalize file version URIs prior to mapping
    # This is for when local logic is needed to find the IIIF manifest URL from the file version URI.
    # This isn't needed if the file version URI is already a IIIF manifest URL.
    # normalize_digital_object_file_uris

    # Keep default Archival Object mapping behavior.
    super

    # Add local post-processing to mapped fields here when needed.
    # Example: add IIIF manifest metadata as dado_* dynamic fields.
    # Fetches each representative manifest once, then maps all listed keys.
    # add_manifest_metadata_dado_fields([
    #   ['creator', 'ssim'],
    #   ['date_uploaded', 'ssi'],
    #   ['description', 'tesim']
    # ])

  end

  private

  def normalize_digital_object_file_uris
    Array(@json['instances']).each do |instance|
      digital_object = instance.dig('digital_object', '_resolved')
      next unless digital_object

      # Normalize representative_file_version URL (used for dado_identifier_ssm).
      # This is if the file version URI in ASpace links to display the object and additional logic is needed to find the IIIF manifest URL.
      # NY Heritage (CONTENTdm) example:
      # Display URL set as file version URI in ASpace:
      #   https://nyheritage.contentdm.oclc.org/digital/collection/p16202coll7/id/4928/rec/11
      # IIIF manifest URL used to extract metadata and set as dado_identifier_ssm to display the object:
      #   https://nyheritage.contentdm.oclc.org/iiif/2/p16202coll7:4928/manifest.json
      representative = digital_object['representative_file_version']
      if representative && representative['file_uri']
        source_uri = representative['file_uri'].to_s
        host = source_uri.split('/')[0..2].join('/')
        path = source_uri.split('?').first
        path_parts = path.split('/').reject(&:empty?)
        collection = path_parts[path_parts.index('collection') + 1] rescue nil
        record_id = path_parts[path_parts.index('id') + 1] rescue nil

        if host && collection && record_id
          manifest_uri = "#{host}/iiif/2/#{collection}:#{record_id}/manifest.json"
          representative['file_uri'] = manifest_uri
        end
      end
    end
  end

  def normalize_metadata_label(label)
    normalized = label.to_s.downcase.strip.gsub(/[^a-z0-9]+/, '_').gsub(/^_+|_+$/, '')
    return nil if normalized.empty?

    normalized
  end

  def normalize_dado_metadata_field(label, suffix)
    normalized = normalize_metadata_label(label)
    return nil if normalized.nil?

    # Use a Solr dynamic suffix so generated fields are indexable.
    # Example: label "creator", suffix "ssim" -> "dado_creator_ssim"
    "dado_#{normalized}_#{suffix}"
  end

  def add_manifest_metadata_dado_fields(field_specs)
    label_to_field = {}

    Array(field_specs).each do |spec|
      label = spec[0]
      suffix = spec[1]
      normalized_label = normalize_metadata_label(label)
      field_name = normalize_dado_metadata_field(label, suffix)
      next if normalized_label.nil? || field_name.nil?

      label_to_field[normalized_label] = field_name
    end

    return if label_to_field.empty?

    published_digital_object_instances = @json['instances'].select do |instance|
      instance.dig('digital_object', '_resolved', 'publish')
    end

    return if published_digital_object_instances.empty?

    iiif = Arclight::Mapper.iiif_client

    published_digital_object_instances.each do |instance|
      digital_object = instance.dig('digital_object', '_resolved')
      next unless digital_object

      representative = digital_object['representative_file_version']
      next unless representative && representative['file_uri']

      manifest_uri = matched_iiif_manifest_uri(representative['file_uri'])
      next unless manifest_uri

      manifest = iiif.fetch_manifest(manifest_uri)

      Array(manifest.metadata).each do |metadata|
        next unless metadata

        metadata_label = normalize_metadata_label(metadata.label&.value)
        field_name = label_to_field[metadata_label]
        next unless field_name

        # Example:
        # metadata label "creator" in manifest becomes "dado_creator_ssim"
        value = metadata.value&.value.to_s.strip
        next if field_name.nil? || value.empty?

        existing = Array(@map[field_name])
        next if existing.include?(value)

        map_field(field_name, existing + [value])
      end
    end
  end

end
