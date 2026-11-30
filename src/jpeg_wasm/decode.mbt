///|
// The host fills a freshly allocated buffer before the decoder uses it.
#unsafe_skip_stub_check
#borrow(buffer)
extern "wasm" fn fill(buffer : Bytes, length : Int32) -> Unit = "jpeg" "fill"

///|
#unsafe_skip_stub_check
#borrow(data)
extern "wasm" fn consume(data : Bytes, width : Int32, height : Int32) -> Unit = "jpeg" "consume"

///|
#unsafe_skip_stub_check
#borrow(message)
extern "wasm" fn reject(message : Bytes, length : Int32) -> Unit = "jpeg" "reject"

///|
#export_name("decode")
pub fn decode(length : Int32) -> Unit {
  try {
    @vision.check_encoded_image_size(length)
    let encoded = Bytes::make(length, b'\x00')
    fill(encoded, length)
    @vision.decode_page(encoded)
  } catch {
    error => {
      let message = @utf8.encode(error.to_string()[:])
      reject(message, message.length())
    }
  } noraise {
    image => consume(image.data, image.width, image.height)
  }
}
