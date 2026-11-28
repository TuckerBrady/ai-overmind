package main

import "unicode/utf16"

// decodeBlob reads a credential secret stored either as UTF-16LE (what
// cmdkey, PowerShell and writeCredential store) or as UTF-8.
func decodeBlob(b []byte) string {
	if len(b) >= 2 && len(b)%2 == 0 {
		utf16le := true
		for i := 1; i < len(b); i += 2 {
			if b[i] != 0 {
				utf16le = false
				break
			}
		}
		if utf16le {
			u := make([]uint16, len(b)/2)
			for i := range u {
				u[i] = uint16(b[2*i]) | uint16(b[2*i+1])<<8
			}
			return string(utf16.Decode(u))
		}
	}
	return string(b)
}
