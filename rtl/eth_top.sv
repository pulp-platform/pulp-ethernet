// Copyright 2023 ETH Zurich and University of Bologna.
// Solderpad Hardware License, Version 0.51, see LICENSE for details.
// SPDX-License-Identifier: SHL-0.51
//
// Authors:
// - Thiemo Zaugg <zauggth@ethz.ch>
// - Chaoqun Liang <chaoqun.liang@unibo.it>

`include "axi_stream/assign.svh"
`include "axi_stream/typedef.svh"
`include "register_interface/typedef.svh"
`include "register_interface/assign.svh"

module eth_top #(

  /// AXI Stream Data Width
  parameter int unsigned DataWidth       = 64,
  /// AXI Stream Id Width
  parameter int unsigned IdWidth         = 0,
  /// AXI Stream Dest Width = 0
  parameter int unsigned DestWidth       = 0,
  /// AXI Stream User Width
  parameter int unsigned UserWidth       = 1,
  /// Register address width
  parameter int unsigned RegAddrWidth    = 4,
    /// AXI Stream in request struct
  parameter type axi_stream_req_t        = logic,
  /// AXI Stream in response struct
  parameter type axi_stream_rsp_t        = logic,
  /// REGBUS
  parameter type reg2hw_itf_t            = logic,
  parameter type hw2reg_itf_t            = logic

) (
  // Internal clock: 125 MHz for RGMII, the 50 MHz REF_CLK for RMII
  input  wire                                  clk_i        ,
  input  wire                                  rst_ni       ,
  input  wire                                  clk90_int    , // RGMII only
  input  wire                                  clk200_int   , // RGMII only
`ifdef RMII
  // Ethernet: 10/100 RMII, everything on clk_i (REF_CLK)
  input  wire     [1:0]                        phy_rxd      ,
  input  wire                                  phy_crs_dv   ,
  input  wire                                  phy_rx_er    ,
  output wire     [1:0]                        phy_txd      ,
  output wire                                  phy_tx_en    ,
`else
  // Ethernet: 1000BASE-T RGMII
  input  wire                                  phy_rx_clk   ,
  input  wire     [3:0]                        phy_rxd      ,
  input  wire                                  phy_rx_ctl   ,
  output wire                                  phy_tx_clk   ,
  output wire     [3:0]                        phy_txd      ,
  output wire                                  phy_tx_ctl   ,
`endif
  output wire                                  phy_reset_n  ,
  input  wire                                  phy_int_n    ,
  input  wire                                  phy_pme_n    ,
  // MDIO
  input  wire                                  phy_mdio_i   ,
  output reg                                   phy_mdio_o   ,
  output reg                                   phy_mdio_oe  ,
  output wire                                  phy_mdc      ,
  input wire                                   rsp_valid_i  ,
  // AXIS TX/RX
  input  axi_stream_req_t                      tx_axis_req_i,
  output axi_stream_rsp_t                      tx_axis_rsp_o,
  output axi_stream_req_t                      rx_axis_req_o,
  input  axi_stream_rsp_t                      rx_axis_rsp_i,
  // Reg configs
  input  reg2hw_itf_t                          reg2hw_i     ,
  output hw2reg_itf_t                          hw2reg_o     ,
  output logic                                 eth_rx_irq_o ,
  output logic[11:0]                           eth_len_o    ,
  output logic                                 rx_complete_o,
  output logic                                 tx_busy_o    ,
  output logic                                 sync_o
);

// Clock of the received data
  logic mac_rx_clk;
`ifdef RMII
  assign mac_rx_clk = clk_i;       // RMII: TX and RX share REF_CLK
`else
  assign mac_rx_clk = phy_rx_clk;  // RGMII: RX clock comes from the PHY
`endif

// ---------------- axis streams for the framing module ----------------------
  localparam int unsigned FramingDataWidth = 8;
  localparam int unsigned FramingIdWidth   = IdWidth;
  localparam int unsigned FramingDestWidth = DestWidth;
  localparam int unsigned FramingUserWidth = 1;

// AXI stream channels typedefs
  typedef logic [FramingDataWidth-1:0]   framing_tdata_t;
  typedef logic [FramingDataWidth/8-1:0] framing_tstrb_t;
  typedef logic [FramingDataWidth/8-1:0] framing_tkeep_t;
  typedef logic [FramingIdWidth-1:0]     framing_tid_t;
  typedef logic [FramingDestWidth-1:0]   framing_tdest_t;
  typedef logic [FramingUserWidth-1:0]   framing_tuser_t;

  `AXI_STREAM_TYPEDEF_ALL(s_framing, framing_tdata_t, framing_tstrb_t, framing_tkeep_t, framing_tid_t, framing_tdest_t, framing_tuser_t)

// AXI stream signals
  s_framing_req_t s_framing_tx_req;
  s_framing_req_t s_framing_rx_req;
  s_framing_rsp_t s_framing_tx_rsp;
  s_framing_rsp_t s_framing_rx_rsp;
// ---------------- END: axis streams for the framing module ----------------------
  framing_top #(
    .axi_stream_req_t  ( s_framing_req_t ),
    .axi_stream_rsp_t  ( s_framing_rsp_t ),
    .reg2hw_itf_t      ( reg2hw_itf_t    ),
    .hw2reg_itf_t      ( hw2reg_itf_t    ),
    .AW_REGBUS         ( RegAddrWidth    )
  ) i_framing_top (
    .rst_ni         ( rst_ni      ),
    .clk_i          ( clk_i       ),
    .clk90_int      ( clk90_int   ),
    .clk200_int     ( clk200_int  ),
`ifdef RMII
    // Ethernet: 10/100 RMII
    .phy_rxd        ( phy_rxd     ),
    .phy_crs_dv     ( phy_crs_dv  ),
    .phy_rx_er      ( phy_rx_er   ),
    .phy_txd        ( phy_txd     ),
    .phy_tx_en      ( phy_tx_en   ),
`else
    // Ethernet: 1000BASE-T RGMII
    .phy_rx_clk     ( phy_rx_clk  ),
    .phy_rxd        ( phy_rxd     ),
    .phy_rx_ctl     ( phy_rx_ctl  ),
    .phy_tx_clk     ( phy_tx_clk  ),
    .phy_txd        ( phy_txd     ),
    .phy_tx_ctl     ( phy_tx_ctl  ),
`endif
    .phy_reset_n    ( phy_reset_n ),
    .phy_int_n      ( phy_int_n   ),
    .phy_pme_n      ( phy_pme_n   ),

    // MDIO
    .phy_mdio_i     ( phy_mdio_i  ),
    .phy_mdio_o     ( phy_mdio_o  ),
    .phy_mdio_oe    ( phy_mdio_oe ),
    .phy_mdc        ( phy_mdc     ),
    .rsp_valid_i    ( rsp_valid_i ),

    // AXIS TX/RX
    .tx_axis_req_i(s_framing_tx_req),
    .tx_axis_rsp_o(s_framing_tx_rsp),
    .rx_axis_req_o(s_framing_rx_req),
    .rx_axis_rsp_i(s_framing_rx_rsp),

    // Reg Interface
    .reg2hw_i       ( reg2hw_i      ),
    .hw2reg_o       ( hw2reg_o      ),
    .eth_rx_irq_o   ( eth_rx_irq_o  ),
    .eth_len_o      ( eth_len_o     ),
    .rx_complete_o  ( rx_complete_o ),
    .tx_busy_o      ( tx_busy_o     ),
    .sync_o         ( sync_o        )
  );

  axi_stream_dw_downsizer #(
    .DataWidthIn          ( DataWidth        ),
    .DataWidthOut         ( FramingDataWidth ),
    .IdWidth              ( IdWidth          ),
    .DestWidth            ( DestWidth        ),
    .UserWidth            ( UserWidth        ),
    .axi_stream_in_req_t  ( axi_stream_req_t ),
    .axi_stream_in_rsp_t  ( axi_stream_rsp_t ),
    .axi_stream_out_req_t ( s_framing_req_t  ),
    .axi_stream_out_rsp_t ( s_framing_rsp_t  )
  ) i_axi_stream_dw_downsizer (
    .clk_i      ( clk_i            ), // phy_tx_clk does not work
    .rst_ni     ( rst_ni           ),
    .in_req_i   ( tx_axis_req_i    ),
    .in_rsp_o   ( tx_axis_rsp_o    ),
    .out_req_o  ( s_framing_tx_req ),
    .out_rsp_i  ( s_framing_tx_rsp )
  );

  axi_stream_dw_upsizer #(
    .DataWidthIn           ( FramingDataWidth ),
    .DataWidthOut          ( DataWidth        ),
    .IdWidth               ( IdWidth          ),
    .DestWidth             ( DestWidth        ),
    .UserWidth             ( UserWidth        ),
    .axi_stream_in_req_t   ( s_framing_req_t  ),
    .axi_stream_in_rsp_t   ( s_framing_rsp_t  ),
    .axi_stream_out_req_t  ( axi_stream_req_t ),
    .axi_stream_out_rsp_t  ( axi_stream_rsp_t )
  ) i_axi_stream_dw_upsizer (
    .clk_i     ( mac_rx_clk        ),
    .rst_ni    ( rst_ni            ),
    .in_req_i  ( s_framing_rx_req  ),
    .in_rsp_o  ( s_framing_rx_rsp  ),
    .out_req_o ( rx_axis_req_o     ),
    .out_rsp_i ( rx_axis_rsp_i     )
  );

endmodule : eth_top
