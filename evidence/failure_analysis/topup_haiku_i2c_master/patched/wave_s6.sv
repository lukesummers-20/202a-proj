module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [3:0] {
    S_IDLE,
    S_STA_SDAH,
    S_STA_SCLH,
    S_STA_SDAL,
    S_STA_SCLL,
    S_BIT_LO1,
    S_BIT_HI1,
    S_BIT_HI2,
    S_BIT_LO2,
    S_STO_SDAL,
    S_STO_SCLH,
    S_STO_SDAH
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic [15:0] cnt;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  txsh;
  logic [7:0]  rxsh;
  logic        c_sta, c_wr, c_rd, c_sto, c_ack, pend;
  logic [3:0]  bcnt;
  logic        if_flag_q, tip, al, busy, rxack;
  logic        sda_q, scl_q;
  logic [7:0]  rd_mux;

  logic accept, tick, en, ien;
  logic start_det, stop_det, drive_one, lost_bus, stop_other, arb_lost;

  assign tick   = (cnt == 16'd0);
  assign en     = ctr[7];
  assign ien    = ctr[6];
  assign accept = cyc_i & stb_i & ~ack_o;

  assign start_det = scl_i & scl_q & sda_q & ~sda_i;
  assign stop_det  = scl_i & scl_q & ~sda_q & sda_i;

  // Arbitration: the core drives a 1 that the bus does not show
  assign drive_one = ((st == S_BIT_HI1) || (st == S_BIT_HI2)) &&
                     ((c_wr && (bcnt < 4'd8) && txsh[7]) ||
                      (c_rd && (bcnt == 4'd8) && c_ack));
  assign lost_bus  = drive_one & scl_i & ~sda_i;
  assign stop_other = stop_det & (st != S_IDLE) &&
                      (st != S_STO_SCLH) && (st != S_STO_SDAL) && (st != S_STO_SDAH);
  assign arb_lost  = (st != S_IDLE) && (lost_bus || stop_other);

  function automatic logic bitval(input logic wr, input logic [3:0] bc,
                                  input logic [7:0] tx, input logic ackb);
    if (bc < 4'd8) bitval = wr ? tx[7] : 1'b1;
    else           bitval = wr ? 1'b1 : ackb;
  endfunction

  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = ctr;
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, if_flag_q};
      default: rd_mux = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st     <= S_IDLE;
      prer   <= 16'hFFFF;
      cnt    <= 16'd0;
      ctr    <= 8'h00;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      txsh   <= 8'h00;
      rxsh   <= 8'h00;
      c_sta  <= 1'b0;
      c_wr   <= 1'b0;
      c_rd   <= 1'b0;
      c_sto  <= 1'b0;
      c_ack  <= 1'b0;
      pend   <= 1'b0;
      bcnt   <= 4'd0;
      if_flag_q    <= 1'b0;
      tip    <= 1'b0;
      al     <= 1'b0;
      busy   <= 1'b0;
      rxack  <= 1'b0;
      sda_q  <= 1'b1;
      scl_q  <= 1'b1;
      scl_o  <= 1'b1;
      sda_o  <= 1'b1;
      ack_o  <= 1'b0;
      inta_o <= 1'b0;
      dat_o  <= 8'h00;
    end else begin
      sda_q  <= sda_i;
      scl_q  <= scl_i;
      cnt    <= ((cnt == 16'd0) || ((st == S_STA_SCLH || st == S_BIT_HI1 || st == S_STO_SCLH) && !scl_i)) ? prer : cnt - 16'd1;
      ack_o  <= accept;
      inta_o <= if_flag_q & ien;

      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      if (accept && !we_i) dat_o <= rd_mux;

      // Bit engine, advances only on clock-prescaler ticks
      if (tick) begin
        case (st)
          S_IDLE: begin
            if (pend) begin
              pend <= 1'b0;
              if (c_sta) begin
                if (scl_o) begin
                  st <= S_STA_SCLH;
                end else begin
                  st    <= S_STA_SDAH;
                  sda_o <= 1'b1;
                end
              end else if (c_wr || c_rd) begin
                st    <= S_BIT_LO1;
                sda_o <= bitval(c_wr, 4'd0, txsh, c_ack);
              end else if (c_sto) begin
                if (!scl_o) begin
                  st    <= S_STO_SDAL;
                  sda_o <= 1'b0;
                end else begin
                  tip <= 1'b0;
                  if_flag_q <= 1'b1;
                end
              end else begin
                tip <= 1'b0;
                if_flag_q <= 1'b1;
              end
            end
          end

          S_STA_SDAH: begin
            st    <= S_STA_SCLH;
            scl_o <= 1'b1;
          end

          S_STA_SCLH: begin
            if (scl_i) begin
              st    <= S_STA_SDAL;
              sda_o <= 1'b0;
            end
          end

          S_STA_SDAL: begin
            st    <= S_STA_SCLL;
            scl_o <= 1'b0;
          end

          S_STA_SCLL: begin
            st    <= S_BIT_LO1;
            sda_o <= bitval(c_wr, bcnt, txsh, c_ack);
          end

          S_BIT_LO1: begin
            st    <= S_BIT_HI1;
            scl_o <= 1'b1;
          end

          S_BIT_HI1: begin
            if (scl_i) st <= S_BIT_HI2;
          end

          S_BIT_HI2: begin
            st    <= S_BIT_LO2;
            scl_o <= 1'b0;
            if (bcnt < 4'd8) begin
              if (c_rd) begin
                rxsh <= {rxsh[6:0], sda_i};
                if (bcnt == 4'd7) rxr <= {rxsh[6:0], sda_i};
              end
              txsh <= txsh << 1;
            end else begin
              if (c_wr) rxack <= sda_i;
            end
            bcnt <= bcnt + 4'd1;
          end

          S_BIT_LO2: begin
            if (bcnt == 4'd9) begin
              if (c_sto) begin
                st    <= S_STO_SDAL;
                sda_o <= 1'b0;
              end else begin
                st  <= S_IDLE;
                tip <= 1'b0;
                if_flag_q <= 1'b1;
              end
            end else begin
              st    <= S_BIT_LO1;
              sda_o <= bitval(c_wr, bcnt, txsh, c_ack);
            end
          end

          S_STO_SDAL: begin
            st    <= S_STO_SCLH;
            scl_o <= 1'b1;
          end

          S_STO_SCLH: begin
            if (scl_i) begin
              st    <= S_STO_SDAH;
              sda_o <= 1'b1;
            end
          end

          S_STO_SDAH: begin
            st  <= S_IDLE;
            tip <= 1'b0;
            if_flag_q <= 1'b1;
          end

          default: st <= S_IDLE;
        endcase
      end

      // Arbitration lost: release both lines immediately
      if (arb_lost) begin
        st    <= S_IDLE;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        tip   <= 1'b0;
        al    <= 1'b1;
        if_flag_q   <= 1'b1;
        pend  <= 1'b0;
      end

      // Register bus writes (take effect once, at acceptance)
      if (accept && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= dat_i;
          3'd3: txr        <= dat_i;
          3'd4: begin
            if (dat_i[0]) if_flag_q <= 1'b0;
            if (en && (dat_i[4] || dat_i[5] || dat_i[6])) begin
              c_sta <= dat_i[7];
              c_wr  <= dat_i[4];
              c_rd  <= dat_i[5];
              c_sto <= dat_i[6];
              c_ack <= dat_i[3];
              txsh  <= txr;
              bcnt  <= 4'd0;
              tip   <= 1'b1;
              pend  <= 1'b1;
              if (dat_i[7]) al <= 1'b0;
            end
          end
          default: ;
        endcase
      end
    end
  end

endmodule
