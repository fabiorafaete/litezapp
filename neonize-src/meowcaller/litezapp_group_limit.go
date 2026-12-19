package meowcaller

// ConnectedLimit (LiteZapp) devolve o connected-limit da última atualização da chamada em grupo: quantas pessoas
// o servidor aceita conectadas ao mesmo tempo, você incluído. 0 = ainda não informado (chamada 1:1, por exemplo).
func (c *Call) ConnectedLimit() int {
	if c == nil || c.eng == nil {
		return 0
	}
	e := c.eng
	e.mu.Lock()
	defer e.mu.Unlock()
	if m := e.calls[c.id]; m != nil && m.groupUpdate != nil {
		return int(m.groupUpdate.ConnectedLimit)
	}
	return 0
}
