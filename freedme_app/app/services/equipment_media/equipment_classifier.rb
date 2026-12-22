module EquipmentMedia
  # Conservative pilot rules: absent equipment labels are never sufficient to reject.
  class EquipmentClassifier
    EQUIPMENT = ['wheelchair', 'manual wheelchair', 'walker', 'walking frame', 'rollator', 'walking stick', 'walking cane', 'cane', 'crutch', 'crutches', 'shower chair', 'bath chair', 'commode', 'commode chair'].freeze
    # Approved relaxed fallback for walkers that Rekognition labels as carriages/wagons.
    # These labels are only an upload screen; moderators still review the equipment.
    WHEELED_FRAME = ['carriage', 'wagon', 'beach wagon'].freeze
    def self.label_matches?(label, names, confidence)
      label[:confidence].to_f >= confidence &&
        ([label[:name]] + Array(label[:aliases])).any? { |name| names.include?(name.to_s.downcase) }
    end
    UNRELATED = ['dog', 'cat', 'pizza', 'hamburger', 'cake', 'sandwich', 'car', 'motorcycle', 'airplane'].freeze
    def self.classify(labels)
      candidates = labels.select { |l| ([l[:name]] + Array(l[:aliases])).any? { |name| EQUIPMENT.include?(name.to_s.downcase) } }
      return 'recognized' if candidates.any? { |l| l[:confidence].to_f >= 70 }
      dominant = labels.any? do |l|
        UNRELATED.include?(l[:name].to_s.downcase) && l[:confidence].to_f >= 95 &&
          Array(l[:instances]).any? { |i| i[:confidence].to_f >= 95 && i[:area].to_f >= 0.5 }
      end
      return 'uncertain' if candidates.any? && dominant
      return 'unrelated' if dominant
      frame = labels.any? { |label| label_matches?(label, WHEELED_FRAME, 85) }
      wheel = labels.any? { |label| label_matches?(label, ['wheel'], 80) }
      return 'recognized' if frame && wheel
      'uncertain'
    end
  end
end
