import { Route, Routes } from "react-router-dom";
import { Header } from "./components/Header";
import { Footer } from "./components/Footer";
import { NetworkGuard } from "./components/NetworkGuard";
import Home from "./pages/Home";
import MyTickets from "./pages/MyTickets";
import History from "./pages/History";
import Stats from "./pages/Stats";

export default function App() {
  return (
    <div className="app">
      <Header />
      <main className="container">
        <NetworkGuard>
          <Routes>
            <Route path="/" element={<Home />} />
            <Route path="/tickets" element={<MyTickets />} />
            <Route path="/history" element={<History />} />
            <Route path="/burn" element={<Stats />} />
          </Routes>
        </NetworkGuard>
      </main>
      <Footer />
    </div>
  );
}
