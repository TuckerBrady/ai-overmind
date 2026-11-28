//go:build !windows

package main

import "errors"

const credentialStoreAvailable = false

var errNoCredentialStore = errors.New("the credential store is Windows Credential Manager; on this OS use token_file")

func readCredential(string) (string, error) { return "", errNoCredentialStore }

func writeCredential(string, string, string) error { return errNoCredentialStore }
