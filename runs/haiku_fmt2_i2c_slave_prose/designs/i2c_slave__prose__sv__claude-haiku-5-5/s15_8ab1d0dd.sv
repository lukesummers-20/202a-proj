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

    typedef enum logic [2:0] {
        S_IDLE     = 3'd0,
        S_ADDR     = 3'd1,
        S_DATA     = 3'd2,
        S_ACK_TX   = 3'd3,
        S_ACK_WAIT = 3'd4,
        S_RD       = 3'd5,
        S_RD_ACK   = 3'd6,
        S_RD_LOAD  = 3'd7
    } state_t;

    state_t st;

    // Synchronizers and glitch filters for scl and sda_i
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            scl_p  <= scl_f;
            sda_p  <= sda_f;
            // A change is accepted only after 5 consecutive differing samples,
            // so pulses of 4 cycles or fewer are ignored.
            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end
            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    // Event detection on filtered signals
    logic scl_rise, scl_fall, start_ev, stop_ev;
    logic [7:0] rx_byte;
    logic [7:0] rd_val;

    logic [7:0] sh;
    logic [3:0] cnt;
    logic [7:0] ptr;
    logic       got_ptr;
    logic       rw;
    logic [7:0] txb;

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_ev = scl_f & scl_p & sda_p & ~sda_f;
        stop_ev  = scl_f & scl_p & ~sda_p & sda_f;
        rx_byte  = {sh[6:0], sda_f};
        case (ptr)
            8'd0:    rd_val = reg0_o;
            8'd1:    rd_val = reg1_o;
            8'd2:    rd_val = reg2_o;
            8'd3:    rd_val = reg3_o;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            st      <= S_IDLE;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            got_ptr <= 1'b0;
            rw      <= 1'b0;
            cnt     <= 4'd0;
            sh      <= 8'd0;
            txb     <= 8'd0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else if (start_ev) begin
            st      <= S_ADDR;
            cnt     <= 4'd0;
            got_ptr <= 1'b0;
            sda_o   <= 1'b1;
        end else if (stop_ev) begin
            st      <= S_IDLE;
            sda_o   <= 1'b1;
        end else begin
            case (st)
                S_IDLE: begin
                    // ignore bus until next START
                end

                S_ADDR: begin
                    if (scl_rise) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) begin
                            if (sh[6:0] == 7'h3C) begin
                                rw <= sda_f;
                                st <= S_ACK_TX;
                            end else begin
                                st <= S_IDLE;
                            end
                        end
                    end
                end

                S_DATA: begin
                    if (scl_rise) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) begin
                            st <= S_ACK_TX;
                            if (!got_ptr) begin
                                ptr     <= rx_byte;
                                got_ptr <= 1'b1;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= rx_byte;
                                    8'd1: reg1_o <= rx_byte;
                                    8'd2: reg2_o <= rx_byte;
                                    8'd3: reg3_o <= rx_byte;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end
                end

                S_ACK_TX: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        st    <= S_ACK_WAIT;
                    end
                end

                S_ACK_WAIT: begin
                    if (scl_fall) begin
                        if (rw) begin
                            sda_o <= rd_val[7];
                            txb   <= rd_val;
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd1;
                            st    <= S_RD;
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            st    <= S_DATA;
                        end
                    end
                end

                S_RD: begin
                    if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            st    <= S_RD_ACK;
                        end else begin
                            sda_o <= txb[~cnt[2:0]];
                            cnt   <= cnt + 4'd1;
                        end
                    end
                end

                S_RD_ACK: begin
                    if (scl_rise) begin
                        if (sda_f) st <= S_IDLE;      // master NACK: stop sending
                        else       st <= S_RD_LOAD;   // master ACK: send next byte
                    end
                end

                S_RD_LOAD: begin
                    if (scl_fall) begin
                        sda_o <= rd_val[7];
                        txb   <= rd_val;
                        ptr   <= ptr + 8'd1;
                        cnt   <= 4'd1;
                        st    <= S_RD;
                    end
                end

                default: st <= S_IDLE;
            endcase
        end
    end

endmodule
