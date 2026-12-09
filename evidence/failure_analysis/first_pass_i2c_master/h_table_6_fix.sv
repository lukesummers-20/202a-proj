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

  typedef enum logic [2:0] {S_IDLE, S_WAIT, S_STA, S_BYTE, S_STO} state_t;

  state_t      st;
  logic [1:0]  q;
  logic [3:0]  bc;
  logic [7:0]  sh;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        rxack, busy, al, tip, iflag;
  logic [15:0] cnt;
  logic        prev_scl, prev_sda;

  logic acc, tick, adv, active, start_det, stop_det, al_samp, ab;

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign tick     = (cnt == prer);
  assign adv      = tick & (~scl_o | scl_i);
  assign active   = (st == S_STA) || (st == S_BYTE) || (st == S_STO);
  assign start_det = prev_sda & ~sda_i & scl_i & prev_scl;
  assign stop_det  = ~prev_sda & sda_i & scl_i & prev_scl;
  assign al_samp  = adv & (st == S_BYTE) & (q == 2'd2) & sda_o & ~sda_i &
                    ((c_wr & (bc != 4'd8)) | (c_rd & (bc == 4'd8)));
  assign ab       = ((st == S_STA) || (st == S_BYTE)) & (stop_det | al_samp);

  always_comb begin
    inta_o = iflag & ctr[6];
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      ctr     <= 8'h00;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      st      <= S_IDLE;
      q       <= 2'd0;
      bc      <= 4'd0;
      sh      <= 8'h00;
      c_sta   <= 1'b0;
      c_sto   <= 1'b0;
      c_rd    <= 1'b0;
      c_wr    <= 1'b0;
      c_ack   <= 1'b0;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      al      <= 1'b0;
      tip     <= 1'b0;
      iflag   <= 1'b0;
      cnt     <= 16'd0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      scl_o   <= 1'b1;
      sda_o   <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      cnt      <= (tick || st == S_IDLE || st == S_WAIT || (scl_o & ~scl_i)) ? 16'd0 : cnt + 16'd1;
      ack_o    <= acc;

      // bus busy tracking
      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // register bus access
      if (acc) begin
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= {dat_i[7:6], 6'b000000};
            3'd3: txr        <= dat_i;
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0: dat_o <= prer[7:0];
            3'd1: dat_o <= prer[15:8];
            3'd2: dat_o <= ctr;
            3'd3: dat_o <= rxr;
            3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
            default: dat_o <= 8'h00;
          endcase
        end
      end

      // IACK clear
      if (acc && we_i && (adr_i == 3'd4) && dat_i[0])
        iflag <= 1'b0;

      // command acceptance (only when core is idle or waiting)
      if (acc && we_i && (adr_i == 3'd4) && ctr[7] &&
          (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4]) &&
          ((st == S_IDLE) || (st == S_WAIT))) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        if (dat_i[7]) al <= 1'b0;
        tip <= dat_i[5] | dat_i[4];
        q   <= 2'd0;
        bc  <= 4'd0;
        if (dat_i[7]) begin
          st    <= S_STA;
          sda_o <= 1'b1;
        end else if (dat_i[5] | dat_i[4]) begin
          st    <= S_BYTE;
          sh    <= txr;
          scl_o <= 1'b0;
          sda_o <= dat_i[4] ? txr[7] : 1'b1;
        end else begin
          st    <= S_STO;
          scl_o <= 1'b0;
          sda_o <= 1'b0;
        end
      end

      // arbitration lost: release lines and abandon command
      if (ab) begin
        st    <= S_IDLE;
        q     <= 2'd0;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        al    <= 1'b1;
        iflag <= 1'b1;
        tip   <= 1'b0;
      end else if (active && adv) begin
        case (st)
          S_STA: begin
            case (q)
              2'd0: begin q <= 2'd1; scl_o <= 1'b1; end
              2'd1: begin q <= 2'd2; sda_o <= 1'b0; end
              2'd2: begin q <= 2'd3; scl_o <= 1'b0; end
              default: begin
                q <= 2'd0;
                if (c_wr | c_rd) begin
                  st    <= S_BYTE;
                  bc    <= 4'd0;
                  sh    <= txr;
                  sda_o <= c_wr ? txr[7] : 1'b1;
                end else begin
                  st    <= S_STO;
                  sda_o <= 1'b0;
                end
              end
            endcase
          end

          S_BYTE: begin
            case (q)
              2'd0: begin q <= 2'd1; scl_o <= 1'b1; end
              2'd1: begin q <= 2'd2; end
              2'd2: begin
                q <= 2'd3;
                scl_o <= 1'b0;
                if (c_wr && (bc == 4'd8)) rxack <= sda_i;
                if (c_rd && (bc != 4'd8)) rxr <= {rxr[6:0], sda_i};
              end
              default: begin
                q <= 2'd0;
                if (bc < 4'd7) begin
                  bc    <= bc + 4'd1;
                  sh    <= {sh[6:0], 1'b0};
                  sda_o <= c_wr ? sh[6] : 1'b1;
                end else if (bc == 4'd7) begin
                  bc    <= 4'd8;
                  sda_o <= c_wr ? 1'b1 : c_ack;
                end else begin
                  if (c_sto) begin
                    st    <= S_STO;
                    sda_o <= 1'b0;
                  end else begin
                    st    <= S_WAIT;
                    iflag <= 1'b1;
                    tip   <= 1'b0;
                  end
                end
              end
            endcase
          end

          S_STO: begin
            case (q)
              2'd0: begin q <= 2'd1; scl_o <= 1'b1; end
              2'd1: begin q <= 2'd2; sda_o <= 1'b1; end
              default: begin
                q     <= 2'd0;
                st    <= S_IDLE;
                iflag <= 1'b1;
                tip   <= 1'b0;
              end
            endcase
          end

          default: ;
        endcase
      end
    end
  end

endmodule
