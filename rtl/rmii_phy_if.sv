// Copyright 2026 Fondazione Chips-IT.
// Solderpad Hardware License, Version 0.51, see LICENSE for details.
// SPDX-License-Identifier: SHL-0.51
//
// RMII PHY interface (10/100 Mb/s).
//
// Converts the RMII pins (2-bit "dibits" on a 50 MHz REF_CLK) into the MII
// nibble interface that the MAC (eth_mac_1g with mii_select = 1) already
// understands. Everything runs on REF_CLK: the MAC is told when a nibble is
// ready through the two clock enables.
//
//   speed_100_i = 1 : 100 Mb/s, one dibit every REF_CLK cycle
//   speed_100_i = 0 :  10 Mb/s, one dibit every 10 REF_CLK cycles
//
// A nibble is made of two dibits, the low one first:
//   nibble[1:0] = first dibit, nibble[3:2] = second dibit

module rmii_phy_if (
  input  logic       clk_i,            // RMII REF_CLK, 50 MHz
  input  logic       rst_ni,
  input  logic       speed_100_i,      // 1: 100 Mb/s, 0: 10 Mb/s

  // MII side, towards the MAC
  output logic       mac_rx_clk_en_o,  // one pulse per received nibble
  output logic [3:0] mac_rxd_o,
  output logic       mac_rx_dv_o,
  output logic       mac_rx_er_o,
  output logic       mac_tx_clk_en_o,  // one pulse per nibble to transmit
  input  logic [3:0] mac_txd_i,
  input  logic       mac_tx_en_i,

  // RMII pins, towards the PHY
  input  logic [1:0] phy_rxd_i,
  input  logic       phy_crs_dv_i,
  input  logic       phy_rx_er_i,      // tie to 0 if the PHY has no RX_ER
  output logic [1:0] phy_txd_o,
  output logic       phy_tx_en_o
);

  localparam logic [1:0] PreambleDibit = 2'b01;  // 0x55 sent LSB first
  localparam logic [1:0] SfdLastDibit  = 2'b11;  // last dibit of 0xD5

  // ---------------------------------------------------------------------------
  // Dibit slot timing
  // ---------------------------------------------------------------------------
  // A "slot" is the time one dibit stays on the pins: 1 cycle at 100 Mb/s,
  // 10 cycles at 10 Mb/s. slot_end marks the last cycle of every slot. At
  // 10 Mb/s the PHY repeats each dibit for 10 cycles, so sampling once every
  // 10 cycles (at any fixed phase) reads every dibit exactly once.
  logic [3:0] slot_cnt_q;
  logic       slot_end;

  assign slot_end = speed_100_i || (slot_cnt_q == 4'd9);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      slot_cnt_q <= '0;
    end else if (slot_end) begin
      slot_cnt_q <= '0;
    end else begin
      slot_cnt_q <= slot_cnt_q + 4'd1;
    end
  end

  // ---------------------------------------------------------------------------
  // Receive: dibits -> nibbles
  // ---------------------------------------------------------------------------
  // Register the pins first (input flops, close to the pads).
  logic [1:0] rxd_q;
  logic       crs_dv_q;
  logic       rx_er_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      rxd_q    <= '0;
      crs_dv_q <= 1'b0;
      rx_er_q  <= 1'b0;
    end else begin
      rxd_q    <= phy_rxd_i;
      crs_dv_q <= phy_crs_dv_i;
      rx_er_q  <= phy_rx_er_i;
    end
  end

  logic       rx_in_frame_q;     // between the first preamble dibit and the end of frame
  logic       rx_in_preamble_q;  // SFD not seen yet: alignment can still change
  logic       rx_second_dibit_q; // 1: the next dibit is the high half of a nibble
  logic [1:0] rx_low_dibit_q;    // first (low) dibit of the current nibble
  logic       rx_low_er_q;       // RX_ER seen on the first dibit

  logic       rx_frame_start;
  logic       rx_sfd_misaligned;
  logic       rx_nibble_done;

  // First preamble dibit: start a frame and use this dibit as the low half.
  assign rx_frame_start    = !rx_in_frame_q && crs_dv_q && (rxd_q == PreambleDibit);
  // SFD end on a low-half slot: the PHY dropped one preamble dibit. Close the
  // nibble right now with the previous preamble dibit as low half. This only
  // repeats a preamble dibit, which the MAC ignores.
  assign rx_sfd_misaligned = rx_in_frame_q && rx_in_preamble_q && !rx_second_dibit_q &&
                             (rxd_q == SfdLastDibit);
  assign rx_nibble_done    = slot_end && (rx_second_dibit_q || rx_sfd_misaligned);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      rx_in_frame_q     <= 1'b0;
      rx_in_preamble_q  <= 1'b0;
      rx_second_dibit_q <= 1'b0;
      rx_low_dibit_q    <= '0;
      rx_low_er_q       <= 1'b0;
      mac_rx_clk_en_o   <= 1'b0;
      mac_rxd_o         <= '0;
      mac_rx_dv_o       <= 1'b0;
      mac_rx_er_o       <= 1'b0;
    end else begin
      mac_rx_clk_en_o <= 1'b0;

      if (slot_end) begin
        // Nibble output. The MAC needs enable pulses also when idle (with
        // DV = 0), to flush the last bytes of a frame out of its pipeline.
        if (rx_nibble_done) begin
          mac_rx_clk_en_o <= 1'b1;
          mac_rxd_o       <= {rxd_q, rx_low_dibit_q};
          mac_rx_dv_o     <= rx_in_frame_q && crs_dv_q;
          mac_rx_er_o     <= rx_in_frame_q && crs_dv_q && (rx_er_q || rx_low_er_q);
        end

        // Frame tracking and dibit alignment
        if (rx_frame_start) begin
          rx_in_frame_q     <= 1'b1;
          rx_in_preamble_q  <= 1'b1;
          rx_low_dibit_q    <= rxd_q;
          rx_low_er_q       <= rx_er_q;
          rx_second_dibit_q <= 1'b1;
        end else if (rx_nibble_done) begin
          rx_second_dibit_q <= 1'b0;
          if (!crs_dv_q) begin
            rx_in_frame_q <= 1'b0;  // no data on the second dibit: end of frame
          end
          if (rxd_q == SfdLastDibit) begin
            rx_in_preamble_q <= 1'b0;
          end
        end else begin
          rx_low_dibit_q    <= rxd_q;
          rx_low_er_q       <= rx_er_q;
          rx_second_dibit_q <= 1'b1;
        end
      end
    end
  end

  // ---------------------------------------------------------------------------
  // Transmit: nibbles -> dibits
  // ---------------------------------------------------------------------------
  // The MAC updates its nibble right after mac_tx_clk_en_o (end of the second
  // slot). The output flops add one cycle of delay to every dibit, so each
  // dibit still lasts exactly one slot.
  logic tx_second_dibit_q;

  assign mac_tx_clk_en_o = slot_end && tx_second_dibit_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      tx_second_dibit_q <= 1'b0;
      phy_txd_o         <= '0;
      phy_tx_en_o       <= 1'b0;
    end else begin
      if (slot_end) begin
        tx_second_dibit_q <= !tx_second_dibit_q;
      end
      // RMII has no TX_ER: a MAC error just ends up as a bad FCS.
      phy_txd_o   <= tx_second_dibit_q ? mac_txd_i[3:2] : mac_txd_i[1:0];
      phy_tx_en_o <= mac_tx_en_i;
    end
  end

endmodule : rmii_phy_if
