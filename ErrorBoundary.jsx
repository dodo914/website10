import React from 'react'
export default class ErrorBoundary extends React.Component {
  state = { failed: false }
  static getDerivedStateFromError() { return { failed: true } }
  componentDidCatch(e) { console.error(e) }
  render() {
    if (this.state.failed) return <div className="narrow center" style={{ padding: 40 }}><h1>Something went wrong</h1><p>Please reload the page.</p><button className="btn" onClick={() => location.reload()}>Reload</button></div>
    return this.props.children
  }
}
