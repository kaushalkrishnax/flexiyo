export const MODEL_MANIFEST = [
  {
    id: 'edgesam',
    name: 'EdgeSAM',
    variant: 'edge_sam_3x',
    approxMb: 38.0,
    encoder: {
      filename: 'edge_sam_3x_encoder.onnx',
      url: 'https://huggingface.co/chongzhou/EdgeSAM/resolve/main/edge_sam_3x_encoder.onnx',
    },
    decoder: {
      filename: 'edge_sam_3x_decoder.onnx',
      url: 'https://huggingface.co/chongzhou/EdgeSAM/resolve/main/edge_sam_3x_decoder.onnx',
    },
  },
  {
    id: 'mobilesam',
    name: 'MobileSAM',
    variant: 'vit_t',
    approxMb: 55.3,
    encoder: {
      filename: 'mobile_sam_image_encoder.onnx',
      url: 'https://huggingface.co/Acly/MobileSAM/resolve/main/mobile_sam_image_encoder.onnx',
    },
    decoder: {
      filename: 'sam_mask_decoder_single.onnx',
      url: 'https://huggingface.co/Acly/MobileSAM/resolve/main/sam_mask_decoder_single.onnx',
    },
  },
  {
    id: 'edgetam',
    name: 'EdgeTAM',
    variant: 'edgetam',
    approxMb: 36.3,
    encoder: {
      filename: 'edgetam_encoder.onnx',
      url: 'https://huggingface.co/bukuroo/EdgeTAM-ONNX/resolve/main/edgetam_encoder.onnx',
    },
    decoder: {
      filename: 'edgetam_decoder.onnx',
      url: 'https://huggingface.co/bukuroo/EdgeTAM-ONNX/resolve/main/edgetam_decoder.onnx',
    },
  },
];
