module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [3:0] {
        IDLE, RX, AKD, AKH, AKE, TX, TXH, TXR, TXA, TXE
    } state_t;

    typedef enum logic [1:0] {
        K_ADDR, K_PTR, K_WDATA, K_RADDR
    } kind_t;

    state_t      st;
    kind_t       kind;
    logic [7:0]  ptr;
    logic [7:0]  shreg;
    logic [7:0]  txbyte;
    logic [2:0]  cnt;

    // Glitch filter histories and filtered lines
    logic [4:0] scl_h, sda_h;
    logic [4:0] scl_w, sda_w;
    logic       scl_s, sda_s;
    logic       scl_p, sda_p;

    // Edge / condition events
    logic scl_rise, scl_fall, start_ev, stop_ev;

    function automatic logic [7:0] readval(input logic [7:0] p);
        case (p)
            8'd0:    readval = reg0_o;
            8'd1:    readval = reg1_o;
            8'd2:    readval = reg2_o;
            8'd3:    readval = reg3_o;
            8'd4:    readval = reg4_i;
            8'd5:    readval = reg5_i;
            8'd6:    readval = reg6_i;
            8'd7:    readval = reg7_i;
            default: readval = 8'h00;
        endcase
    endfunction

    // Filter windows include the current sample
    always_comb begin
        scl_w = {scl_h[3:0], scl};
        sda_w = {sda_h[3:0], sda_i};
    end

    // Glitch filter: a level changes only after 5 consecutive equal samples
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_h <= 5'h1f;
            sda_h <= 5'h1f;
            scl_s <= 1'b1;
            sda_s <= 1'b1;
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_h <= scl_w;
            sda_h <= sda_w;
            if (&scl_w)        scl_s <= 1'b1;
            else if (~|scl_w)  scl_s <= 1'b0;
            if (&sda_w)        sda_s <= 1'b1;
            else if (~|sda_w)  sda_s <= 1'b0;
            scl_p <= scl_s;
            sda_p <= sda_s;
        end
    end

    always_comb begin
        scl_rise = scl_s & ~scl_p;
        scl_fall = ~scl_s & scl_p;
        start_ev = (~sda_s & sda_p) & scl_s;
        stop_ev  = (sda_s & ~sda_p) & scl_s;
    end

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            st     <= IDLE;
            kind   <= K_ADDR;
            ptr    <= 8'h00;
            shreg  <= 8'h00;
            txbyte <= 8'h00;
            cnt    <= 3'd0;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else if (start_ev) begin
            st    <= RX;
            kind  <= K_ADDR;
            cnt   <= 3'd0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
            st    <= IDLE;
            sda_o <= 1'b1;
        end else begin
            case (st)
                IDLE: begin
                    // ignore bus until START
                end

                RX: begin
                    if (scl_rise) begin
                        shreg <= {shreg[6:0], sda_s};
                        cnt   <= cnt + 3'd1;
                        if (cnt == 3'd7) st <= AKD;
                    end
                end

                AKD: begin
                    if (scl_fall) begin
                        case (kind)
                            K_ADDR: begin
                                if (shreg[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    kind  <= shreg[0] ? K_RADDR : K_PTR;
                                    st    <= AKH;
                                end else begin
                                    sda_o <= 1'b1;
                                    st    <= IDLE;
                                end
                            end
                            K_PTR: begin
                                sda_o <= 1'b0;
                                ptr   <= shreg;
                                kind  <= K_WDATA;
                                st    <= AKH;
                            end
                            K_WDATA: begin
                                sda_o <= 1'b0;
                                ptr   <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= shreg;
                                    8'd1: reg1_o <= shreg;
                                    8'd2: reg2_o <= shreg;
                                    8'd3: reg3_o <= shreg;
                                    default: ;
                                endcase
                                st <= AKH;
                            end
                            default: begin
                                sda_o <= 1'b1;
                                st    <= IDLE;
                            end
                        endcase
                    end
                end

                AKH: begin
                    if (scl_rise) st <= AKE;
                end

                AKE: begin
                    if (scl_fall) begin
                        if (kind == K_RADDR) begin
                            txbyte <= readval(ptr);
                            ptr    <= ptr + 8'd1;
                            sda_o  <= readval(ptr) [7];
                            cnt    <= 3'd0;
                            st     <= TXH;
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 3'd0;
                            st    <= RX;
                        end
                    end
                end

                TX: begin
                    if (scl_fall) begin
                        sda_o <= txbyte[~cnt];
                        st    <= TXH;
                    end
                end

                TXH: begin
                    if (scl_rise) begin
                        if (cnt == 3'd7) begin
                            st <= TXR;
                        end else begin
                            cnt <= cnt + 3'd1;
                            st  <= TX;
                        end
                    end
                end

                TXR: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        st    <= TXA;
                    end
                end

                TXA: begin
                    if (scl_rise) begin
                        if (!sda_s) st <= TXE;
                        else        st <= IDLE;
                    end
                end

                TXE: begin
                    if (scl_fall) begin
                        txbyte <= readval(ptr);
                        ptr    <= ptr + 8'd1;
                        sda_o  <= readval(ptr) [7];
                        cnt    <= 3'd0;
                        st     <= TXH;
                    end
                end

                default: st <= IDLE;
            endcase
        end
    end

    // Note: the TXE/AKE load of txbyte uses the same value as readval(ptr)[7]
    // so TX bit selection with txbyte[~cnt] is consistent with the driven bit 7.

endmodule
