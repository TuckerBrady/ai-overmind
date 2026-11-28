//go:build windows

package main

import (
	"errors"
	"fmt"
	"syscall"
	"unicode/utf16"
	"unsafe"
)

var (
	advapi32      = syscall.NewLazyDLL("advapi32.dll")
	procCredRead  = advapi32.NewProc("CredReadW")
	procCredWrite = advapi32.NewProc("CredWriteW")
	procCredFree  = advapi32.NewProc("CredFree")
)

const (
	credTypeGeneric          = 1
	credPersistLocalMachine  = 2
	errorNotFound            = syscall.Errno(1168)
	credentialStoreAvailable = true
)

// credentialW mirrors the Win32 CREDENTIALW structure.
type credentialW struct {
	Flags              uint32
	Type               uint32
	TargetName         *uint16
	Comment            *uint16
	LastWritten        syscall.Filetime
	CredentialBlobSize uint32
	CredentialBlob     *byte
	Persist            uint32
	AttributeCount     uint32
	Attributes         uintptr
	TargetAlias        *uint16
	UserName           *uint16
}

// readCredential returns the secret of a generic credential in Windows
// Credential Manager. cmdkey and PowerShell store it as UTF-16; a UTF-8
// blob is accepted too.
func readCredential(target string) (string, error) {
	name, err := syscall.UTF16PtrFromString(target)
	if err != nil {
		return "", err
	}
	var c *credentialW
	r, _, e := procCredRead.Call(uintptr(unsafe.Pointer(name)), credTypeGeneric, 0, uintptr(unsafe.Pointer(&c)))
	if r == 0 {
		if errors.Is(e, errorNotFound) {
			return "", fmt.Errorf("no generic credential %q in Windows Credential Manager", target)
		}
		return "", fmt.Errorf("reading credential %q: %v", target, e)
	}
	defer procCredFree.Call(uintptr(unsafe.Pointer(c)))
	blob := unsafe.Slice(c.CredentialBlob, c.CredentialBlobSize)
	return decodeBlob(blob), nil
}

// writeCredential stores secret as a generic credential, replacing any
// credential with the same target.
func writeCredential(target, user, secret string) error {
	name, err := syscall.UTF16PtrFromString(target)
	if err != nil {
		return err
	}
	u, err := syscall.UTF16PtrFromString(user)
	if err != nil {
		return err
	}
	blob := encodeBlob(secret)
	c := credentialW{
		Type:               credTypeGeneric,
		TargetName:         name,
		CredentialBlobSize: uint32(len(blob)),
		CredentialBlob:     &blob[0],
		Persist:            credPersistLocalMachine,
		UserName:           u,
	}
	r, _, e := procCredWrite.Call(uintptr(unsafe.Pointer(&c)), 0)
	if r == 0 {
		return fmt.Errorf("writing credential %q: %v", target, e)
	}
	return nil
}

func encodeBlob(s string) []byte {
	u := utf16.Encode([]rune(s))
	b := make([]byte, 2*len(u))
	for i, v := range u {
		b[2*i], b[2*i+1] = byte(v), byte(v>>8)
	}
	return b
}

var procCredDelete = advapi32.NewProc("CredDeleteW")

// deleteCredential removes a generic credential. Tests use it to clean up.
func deleteCredential(target string) error {
	name, err := syscall.UTF16PtrFromString(target)
	if err != nil {
		return err
	}
	if r, _, e := procCredDelete.Call(uintptr(unsafe.Pointer(name)), credTypeGeneric, 0); r == 0 {
		return fmt.Errorf("deleting credential %q: %v", target, e)
	}
	return nil
}
