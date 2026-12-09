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

  typedef enum logic [2:0] {E_IDLE, E_WAIT, E_START, E_BIT, E_STOP} eng_t;

  // registers
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxsh;
  logic        rxack, busy, al, tip, ifl;
  logic [15:0] cnt;
  logic        sda_q, scl_q;
  eng_t        st;
  logic [1:0]  ph;
  logic [2:0]  bcnt;
  logic        ack_ph;
  logic        pend;
  logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        scl_r, sda_r;

  // combinational helpers
  logic        tick;
  logic        acc;
  logic        start_ev, stop_ev;
  logic        al_bit, al_stop, al_evt;
  logic [7:0]  rd_data;

  assign tick     = (cnt == 16'd0);
  assign acc      = cyc_i & stb_i & ~ack_o;
  assign start_ev = scl_q & scl_i & sda_q & ~sda_i;
  assign stop_ev  = scl_q & scl_i & ~sda_q & sda_i;

  assign al_bit  = tick && (st == E_BIT) && (ph == 2'd2) && sda_r && ~sda_i &&
                   ((cmd_wr && ~ack_ph) || (cmd_rd && ack_ph));
  assign al_stop = stop_ev && ((st == E_BIT) || (st == E_START));
  assign al_evt  = al_bit | al_stop;

  assign scl_o  = scl_r;
  assign sda_o  = sda_r;
  assign inta_o = ifl & ctr[6];

  always_comb begin
    case (adr_i)
      3'd0:    rd_data = prer[7:0];
      3'd1:    rd_data = prer[15:8];
      3'd2:    rd_data = ctr;
      3'd3:    rd_data = rxsh;
      3'd4:    rd_data = {rxack, busy, al, 3'b000, tip, ifl};
      default: rd_data = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      ctr     <= 8'h00;
      txr     <= 8'h00;
      rxsh    <= 8'h00;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      al      <= 1'b0;
      tip     <= 1'b0;
      ifl     <= 1'b0;
      cnt     <= 16'd0;
      sda_q   <= 1'b1;
      scl_q   <= 1'b1;
      st      <= E_IDLE;
      ph      <= 2'd0;
      bcnt    <= 3'd0;
      ack_ph  <= 1'b0;
      pend    <= 1'b0;
      cmd_sto <= 1'b0;
      cmd_rd  <= 1'b0;
      cmd_wr  <= 1'b0;
      cmd_ack <= 1'b0;
      scl_r   <= 1'b1;
      sda_r   <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      ack_o <= acc;
      sda_q <= sda_i;
      scl_q <= scl_i;
      cnt   <= tick ? prer : cnt - 16'd1;

      // ---------------- register bus ----------------
      if (acc) begin
        dat_o <= rd_data;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= {dat_i[7:6], 6'b000000};
            3'd3: txr        <= dat_i;
            3'd4: begin
              if (dat_i[0]) ifl <= 1'b0;
              if (ctr[7] && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                tip     <= dat_i[5] | dat_i[4];
                if (dat_i[7]) al <= 1'b0;
                pend    <= 1'b1; cnt <= prer;
                ph      <= 2'd0;
                bcnt    <= 3'd0;
                ack_ph  <= 1'b0;
                if (dat_i[7])            st <= E_START;
                else if (dat_i[5] | dat_i[4]) st <= E_BIT;
                else                     st <= E_STOP;
              end
            end
            default: ;
          endcase
        end
      end

      // ---------------- bit engine (advances on prescaler ticks) ----------------
      if (tick) begin
        if (pend) begin
          pend  <= 1'b0;
          scl_r <= 1'b0;
          case (st)
            E_START: sda_r <= 1'b1;
            E_BIT:   sda_r <= cmd_wr ? txr[7] : 1'b1;
            E_STOP:  sda_r <= 1'b0;
            default: ;
          endcase
        end else begin
          case (st)
            E_START: begin
              case (ph)
                2'd0: begin
                  ph    <= 2'd1;
                  scl_r <= 1'b1;
                end
                2'd1: begin
                  if (scl_i) begin
                    ph    <= 2'd2;
                    sda_r <= 1'b0;
                  end
                end
                2'd2: begin
                  ph    <= 2'd3;
                  scl_r <= 1'b0;
                end
                default: begin
                  ph <= 2'd0;
                  if (cmd_wr || cmd_rd) begin
                    st   <= E_BIT;
                    bcnt <= 3'd0;
                    ack_ph <= 1'b0;
                    sda_r <= cmd_wr ? txr[7] : 1'b1;
                  end else if (cmd_sto) begin
                    st    <= E_STOP;
                    sda_r <= 1'b0;
                  end else begin
                    st  <= E_WAIT;
                    ifl <= 1'b1;
                    tip <= 1'b0;
                  end
                end
              endcase
            end

            E_BIT: begin
              case (ph)
                2'd0: begin
                  ph    <= 2'd1;
                  scl_r <= 1'b1;
                end
                2'd1: begin
                  if (scl_i) ph <= 2'd2;
                end
                2'd2: begin
                  ph    <= 2'd3;
                  scl_r <= 1'b0;
                  if (!ack_ph) begin
                    if (cmd_rd) rxsh <= {rxsh[6:0], sda_i};
                  end else begin
                    if (cmd_wr) rxack <= sda_i;
                  end
                end
                default: begin
                  ph <= 2'd0;
                  if (!ack_ph) begin
                    if (bcnt == 3'd7) begin
                      ack_ph <= 1'b1;
                      bcnt   <= 3'd0;
                      sda_r  <= cmd_wr ? 1'b1 : cmd_ack;
                    end else begin
                      bcnt  <= bcnt + 3'd1;
                      sda_r <= cmd_wr ? txr[3'd6 - bcnt] : 1'b1;
                    end
                  end else begin
                    ack_ph <= 1'b0;
                    bcnt   <= 3'd0;
                    if (cmd_sto) begin
                      st    <= E_STOP;
                      sda_r <= 1'b0;
                    end else begin
                      st  <= E_WAIT;
                      ifl <= 1'b1;
                      tip <= 1'b0;
                    end
                  end
                end
              endcase
            end

            E_STOP: begin
              case (ph)
                2'd0: begin
                  ph    <= 2'd1;
                  scl_r <= 1'b1;
                end
                2'd1: begin
                  if (scl_i) ph <= 2'd2;
                end
                default: begin
                  st    <= E_IDLE;
                  ph    <= 2'd0;
                  sda_r <= 1'b1;
                  scl_r <= 1'b1;
                  ifl   <= 1'b1;
                  tip   <= 1'b0;
                end
              endcase
            end

            default: ; // E_IDLE, E_WAIT: nothing on tick
          endcase
        end
      end

      // ---------------- arbitration lost (overrides) ----------------
      if (al_evt) begin
        st    <= E_IDLE;
        ph    <= 2'd0;
        pend  <= 1'b0;
        sda_r <= 1'b1;
        scl_r <= 1'b1;
        tip   <= 1'b0;
        al    <= 1'b1;
        ifl   <= 1'b1;
      end

      // ---------------- bus busy tracking ----------------
      if (start_ev)
        busy <= 1'b1;
      else if (stop_ev)
        busy <= 1'b0;
    end
  end

endmodule
