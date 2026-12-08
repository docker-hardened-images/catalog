# Takes nothing and initialises OpenSSL with OPENSSL_INIT_NO_ATEXIT before any
# module uses it, so OpenSSL registers no exit handler.
import ctypes

_init = ctypes.CDLL("libcrypto.so.3").OPENSSL_init_crypto
_init.argtypes = [ctypes.c_uint64, ctypes.c_void_p]
_init.restype = ctypes.c_int
_init(0x00080000, None)
