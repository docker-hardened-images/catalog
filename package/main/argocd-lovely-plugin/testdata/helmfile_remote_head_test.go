// Copied into Helmfile's pkg/remote for the package build.
package remote

import (
	"net/http"
	"testing"
)

func TestDHIHTTPFileExistsClosesNonSuccessResponse(t *testing.T) {
	body := &dhiHEADBody{}
	client := http.DefaultClient
	t.Cleanup(func() { http.DefaultClient = client })
	http.DefaultClient = &http.Client{Transport: dhiHEADTransport{body}}

	if err := HttpFileExists("https://example.invalid/values.yaml"); err == nil {
		t.Fatal("HttpFileExists accepted a 404 response")
	}
	if !body.closed {
		t.Fatal("HttpFileExists did not close the body of the 404 response")
	}
}

type dhiHEADBody struct {
	closed bool
}

func (*dhiHEADBody) Read(p []byte) (int, error) { return http.NoBody.Read(p) }

func (b *dhiHEADBody) Close() error {
	b.closed = true
	return nil
}

type dhiHEADTransport struct {
	body *dhiHEADBody
}

func (tr dhiHEADTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	return &http.Response{
		StatusCode: http.StatusNotFound,
		Body:       tr.body,
		Request:    req,
	}, nil
}
