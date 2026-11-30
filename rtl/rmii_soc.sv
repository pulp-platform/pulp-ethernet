// Copyright 2026 Fondazione Chips-IT.
// Solderpad Hardware License, Version 0.51, see LICENSE for details.
// SPDX-License-Identifier: SHL-0.51
//
// RMII top level: the RMII counterpart of rgmii_soc.
//
// Same AXI-Stream and status ports as rgmii_soc, so framing_top only swaps
// the PHY pins. The MAC is the same eth_mac_1g used for RGMII, run in MII
// (nibble) mode; rmii_phy_if turns its nibbles into RMII dibits.
//
// Every signal here runs on the 50 MHz RMII REF_CLK (clk_i): TX, RX and the
// AXI-Stream ports.

module rmii_soc (
  input  logic        clk_i,           // RMII REF_CLK, 50 MHz
  input  logic        rst_i,           // active high, asynchronous
  input  logic        speed_100_i,     // 1: 100 Mb/s, 0: 10 Mb/s

  // Ethernet: RMII
  input  logic [1:0]  phy_rxd,
  input  logic        phy_crs_dv,
  input  logic        phy_rx_er,
  output logic [1:0]  phy_txd,
  output logic        phy_tx_en,
  output logic        phy_reset_n,
  output logic        mac_gmii_tx_en,

  // AXIS input (to transmit)
  input  logic        tx_axis_tvalid,
  input  logic        tx_axis_tlast,
  input  logic [7:0]  tx_axis_tdata,
  output logic        tx_axis_tready,
  input  logic        tx_axis_tuser,

  // AXIS output (received)
  output logic [7:0]  rx_axis_tdata,
  output logic        rx_axis_tvalid,
  output logic        rx_axis_tlast,
  output logic        rx_axis_tuser,

  // Status
  output logic [31:0] rx_fcs_reg,
  output logic [31:0] tx_fcs_reg,
  output logic        tx_busy
);

  assign phy_reset_n = !rst_i;

  // Reset: asserted asynchronously, released synchronously to REF_CLK.
  logic [3:0] rst_sync_q;
  logic       mac_rst;

  always_ff @(posedge clk_i or posedge rst_i) begin
    if (rst_i) begin
      rst_sync_q <= '1;
    end else begin
      rst_sync_q <= {1'b0, rst_sync_q[3:1]};
    end
  end
  assign mac_rst = rst_sync_q[0];

  // MII nibble interface between MAC and RMII PHY interface
  logic       mii_rx_clk_en, mii_tx_clk_en;
  logic [3:0] mii_rxd;
  logic       mii_rx_dv, mii_rx_er;
  logic [7:0] mii_txd;   // the MAC drives the nibble on [3:0] in MII mode
  logic       mii_tx_er;

  rmii_phy_if i_rmii_phy_if (
    .clk_i           ( clk_i          ),
    .rst_ni          ( !mac_rst       ),
    .speed_100_i     ( speed_100_i    ),
    .mac_rx_clk_en_o ( mii_rx_clk_en  ),
    .mac_rxd_o       ( mii_rxd        ),
    .mac_rx_dv_o     ( mii_rx_dv      ),
    .mac_rx_er_o     ( mii_rx_er      ),
    .mac_tx_clk_en_o ( mii_tx_clk_en  ),
    .mac_txd_i       ( mii_txd[3:0]   ),
    .mac_tx_en_i     ( mac_gmii_tx_en ),
    .phy_rxd_i       ( phy_rxd        ),
    .phy_crs_dv_i    ( phy_crs_dv     ),
    .phy_rx_er_i     ( phy_rx_er      ),
    .phy_txd_o       ( phy_txd        ),
    .phy_tx_en_o     ( phy_tx_en      )
  );

  eth_mac_1g #(
    .ENABLE_PADDING   ( 1  ),
    .MIN_FRAME_LENGTH ( 64 )
  ) i_eth_mac (
    .rx_clk             ( clk_i              ),
    .rx_rst             ( mac_rst            ),
    .tx_clk             ( clk_i              ),
    .tx_rst             ( mac_rst            ),
    .tx_axis_tdata      ( tx_axis_tdata      ),
    .tx_axis_tvalid     ( tx_axis_tvalid     ),
    .tx_axis_tready     ( tx_axis_tready     ),
    .tx_axis_tlast      ( tx_axis_tlast      ),
    .tx_axis_tuser      ( tx_axis_tuser      ),
    .rx_axis_tdata      ( rx_axis_tdata      ),
    .rx_axis_tvalid     ( rx_axis_tvalid     ),
    .rx_axis_tlast      ( rx_axis_tlast      ),
    .rx_axis_tuser      ( rx_axis_tuser      ),
    .gmii_rxd           ( {4'b0, mii_rxd}    ),
    .gmii_rx_dv         ( mii_rx_dv          ),
    .gmii_rx_er         ( mii_rx_er          ),
    .gmii_txd           ( mii_txd            ),
    .gmii_tx_en         ( mac_gmii_tx_en     ),
    .gmii_tx_er         ( mii_tx_er          ),
    .rx_clk_enable      ( mii_rx_clk_en      ),
    .tx_clk_enable      ( mii_tx_clk_en      ),
    .rx_mii_select      ( 1'b1               ),  // RMII is 10/100 only: always nibble mode
    .tx_mii_select      ( 1'b1               ),
    .rx_error_bad_frame (                    ),
    .rx_error_bad_fcs   (                    ),
    .rx_fcs_reg         ( rx_fcs_reg         ),
    .tx_fcs_reg         ( tx_fcs_reg         ),
    .ifg_delay          ( 8'd12              ),
    .tx_busy            ( tx_busy            )
  );

endmodule : rmii_soc
