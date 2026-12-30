import 'dart:typed_data';

import 'gpu/gpu.dart' as gpu;

/// The staging area a frame's vertices and uniforms are written into: a small
/// ring of host-visible device buffers that is reused frame after frame.
///
/// It stands in for `gpu.HostBuffer`. Its bump allocator, as shipped in
/// Flutter 3.41 and earlier (fixed upstream in flutter/engine#198120), only
/// moves to the next block when the *start* of an emplacement passes the end of
/// the current one; it never checks whether the payload itself fits. A frame
/// whose emplacements add up past the 1,000,000-byte block — a Stress scene of
/// 250 props already gets there once the ink stream is one quad per slice —
/// then gets a view that straddles the end of the block, and `emplace` throws
/// `Failed to write range (...) to HostBuffer-managed DeviceBuffer`.
///
/// Here the check includes the payload, every emplacement is aligned to the
/// engine's strictest alignment (uniform and storage buffer), blocks are kept
/// per ring slot so a steady scene stops allocating, and each frame cycles to
/// its own slot so buffers still in flight are not overwritten.
class GpuFrameUploads {
  GpuFrameUploads(this._context, {int slots = 4})
      : assert(slots > 0),
        _slots = slots {
    for (var i = 0; i < slots; i++) {
      _blocks.add(<gpu.DeviceBuffer>[]);
    }
  }

  final gpu.GpuContext _context;

  /// How many frames the ring cycles through before a slot is reused: enough
  /// for the frames the raster thread may still hold when the next one is
  /// recorded. The default matches the four render targets.
  final int _slots;

  /// The blocks each ring slot used on its last turn.
  final List<List<gpu.DeviceBuffer>> _blocks = <List<gpu.DeviceBuffer>>[];

  /// The length of the first block of a slot, and the granularity of the ones
  /// allocated for oversized emplacements — big enough that a small scene pays
  /// no extra allocation, small enough that the idle ring stays cheap.
  static const int _blockGranularity = 64 * 1024;

  static const int _firstBlockLength = 1024 * 1024;

  /// The alignment every emplacement is padded to. A vertex stream needs far
  /// less, and this build has no storage buffers; the uniform alignment is
  /// what `HostBuffer` aligns to as well, and it keeps every view valid for a
  /// uniform binding.
  late final int _alignment = _context.minimumUniformByteAlignment;

  /// Staged payload and resident buffer writes, excluding alignment padding.
  int bytesWritten = 0;

  int _slot = -1;
  int _block = 0;
  int _offset = 0;

  /// Starts a frame on the next ring slot, reusing the blocks that slot holds.
  void reset() {
    bytesWritten = 0;
    _slot = (_slot + 1) % _slots;
    _block = 0;
    _offset = 0;
  }

  /// Writes [bytes] into the frame's staging buffers and returns the view that
  /// references them. The data is flushed, so it can be bound right away.
  gpu.BufferView emplace(ByteData bytes) {
    final length = bytes.lengthInBytes;
    var offset = (_offset + _alignment - 1) ~/ _alignment * _alignment;
    var block = _blockAt(_block, 0);
    if (offset + length > block.sizeInBytes) {
      // The payload does not fit in what is left of this block: move to the
      // next one of the slot and grow it when even a fresh block is too small.
      _block++;
      offset = 0;
      block = _blockAt(_block, length);
    }
    if (offset + length > block.sizeInBytes) {
      throw StateError(
        'GpuFrameUploads: $length bytes do not fit in the '
        '${block.sizeInBytes}-byte block reserved for them.',
      );
    }
    if (!block.overwrite(bytes, destinationOffsetInBytes: offset)) {
      throw StateError(
        'GpuFrameUploads: could not write $length bytes at offset $offset '
        'of a ${block.sizeInBytes}-byte device buffer.',
      );
    }
    // `flush` takes the length as given; the older SDKs turn `-1` into an
    // unsigned all-ones, so always pass the exact range.
    block.flush(offsetInBytes: offset, lengthInBytes: length);
    bytesWritten += length;
    _offset = offset + length;
    return gpu.BufferView(block, offsetInBytes: offset, lengthInBytes: length);
  }

  /// The [index]th block of the current slot, allocated (or replaced when it
  /// is too small for [needed]) so that it has at least [needed] bytes.
  gpu.DeviceBuffer _blockAt(int index, int needed) {
    final blocks = _blocks[_slot];
    while (blocks.length <= index) {
      blocks.add(
        _allocate(index == 0 ? _firstBlockLength : _roundUp(needed)),
      );
    }
    var block = blocks[index];
    if (block.sizeInBytes < needed) {
      final replacement = _allocate(_roundUp(needed));
      gpu.gpuHost.releaseBuffer(block);
      blocks[index] = block = replacement;
    }
    return block;
  }

  /// Return staging allocations to the backend on renderer disposal.
  void dispose() {
    for (final blocks in _blocks) {
      for (final block in blocks) {
        gpu.gpuHost.releaseBuffer(block);
      }
      blocks.clear();
    }
  }

  gpu.DeviceBuffer _allocate(int length) =>
      _context.createDeviceBuffer(gpu.StorageMode.hostVisible, length);

  static int _roundUp(int length) =>
      (length + _blockGranularity - 1) ~/ _blockGranularity * _blockGranularity;
}
