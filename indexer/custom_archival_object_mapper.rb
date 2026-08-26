require_relative '../../as_arclight/indexer/lib/mappers/arclight_mapper'

class CustomArchivalObjectMapper < Arclight::ArchivalObjectMapper

  def map
    # Normalize file version URIs prior to mapping
    # This is for when local logic is needed to find the IIIF manifest URL from the file version URI.
    # This isn't needed if the file version URI is already a IIIF manifest URL.
    #normalize_digital_object_file_uris

    # Call super to include the default mapping from ArchivalObjectMapper
    # Alternatively, remove the call to super and implement a complete mapping
    super

    # If this AO has any IIIF manifests associated with it,
    # the last one processed is available in #manifest.
    #if manifest
    #  map_field('alt_thumbnail_ssi', manifest.thumbnail)
    #end

    # Add local post-processing to mapped fields here when needed.
    # Example: add IIIF manifest metadata as dado_* dynamic fields.
    # Uses the manifest already fetched by Arclight::ArchivalObjectMapper.
    #add_manifest_metadata_dado_fields([
    #  ['creator', 'ssim'],
    #  ['date_uploaded', 'ssi'],
    #  ['description', 'tesim']
    #])

  end

  private

  def normalize_digital_object_file_uris
    # Normalize representative_file_version URL (used for dado_identifier_ssm).
    # as_arclight uses file version URIs from two places with different downstream uses:
    # - representative_file_version.file_uri
    # - file_versions[*].file_uri
    # This has to normalize both so all downstream behavior uses the same manifest URL.
    Array(@json['instances']).each do |instance|
      digital_object = instance.dig('digital_object', '_resolved')
      next unless digital_object

      representative = digital_object['representative_file_version']
      if representative && representative['file_uri']
        manifest_uri = build_manifest_uri(representative['file_uri'])
        representative['file_uri'] = manifest_uri if manifest_uri
      end

      # Normalize all file versions too, since as_arclight fetches manifests
      # from digital_object.file_versions during super.
      Array(digital_object['file_versions']).each do |file_version|
        next unless file_version.is_a?(Hash) && file_version['file_uri']

        manifest_uri = build_manifest_uri(file_version['file_uri'])
        file_version['file_uri'] = manifest_uri if manifest_uri
      end
    end
  end

  def build_manifest_uri(file_uri)
    source_uri = file_uri.to_s
    return nil if source_uri.empty?

    # This is if the file version URI in ASpace links to display the object and additional logic is needed to find the IIIF manifest URL.
    # NY Heritage (CONTENTdm) example:
    # Display URL set as file version URI in ASpace:
    #   https://nyheritage.contentdm.oclc.org/digital/collection/p16202coll7/id/4928/rec/11
    # IIIF manifest URL used to extract metadata and set as dado_identifier_ssm to display the object:
    #   https://nyheritage.contentdm.oclc.org/iiif/2/p16202coll7:4928/manifest.json
    host = source_uri.split('/')[0..2].join('/')
    path = source_uri.split('?').first
    path_parts = path.split('/').reject(&:empty?)
    collection = path_parts[path_parts.index('collection') + 1] rescue nil
    record_id = path_parts[path_parts.index('id') + 1] rescue nil

    return nil unless host && collection && record_id

    "#{host}/iiif/2/#{collection}:#{record_id}/manifest.json"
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
    current_manifest = manifest
    return unless current_manifest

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

    Array(current_manifest.metadata).each do |metadata|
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
