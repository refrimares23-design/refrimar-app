package main

import "testing"

// La secuencia continúa entre conexiones y nunca repite el número anterior (ni al dar la vuelta).
func TestSecuenciaPNPNoSeRepite(t *testing.T) {
	secPNP = 0
	previo := siguienteSecPNP()
	if previo < 0x20 || previo >= 0x7F {
		t.Fatalf("primera secuencia fuera de rango: %#x", previo)
	}
	for i := 0; i < 1000; i++ {
		s := siguienteSecPNP()
		if s == previo {
			t.Fatalf("la secuencia %#x se repitió seguida (vuelta %d)", s, i)
		}
		if s < 0x20 || s > 0x7F {
			t.Fatalf("secuencia fuera de rango: %#x", s)
		}
		previo = s
	}
}
